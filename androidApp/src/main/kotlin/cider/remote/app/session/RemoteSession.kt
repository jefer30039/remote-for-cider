package cider.remote.app.session

import cider.remote.CiderApi
import cider.remote.CiderEvents
import cider.remote.CiderRemote
import cider.remote.RemoteSignal
import cider.remote.Link
import cider.remote.app.data.ConnectionStore
import cider.remote.app.data.PcFinder
import cider.remote.app.data.SavedConnection
import io.ktor.client.HttpClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** Estado de la app: sin conexión guardada, o con un [CiderRemote] vivo. */
/** Temporizador de apagado: a una hora ([endsAtMs], reloj de pared) o al acabar la canción actual. */
data class SleepTimer(val endsAtMs: Long = 0L, val endOfTrack: Boolean = false)

sealed interface SessionState {
    data object Loading : SessionState
    data object NotPaired : SessionState
    data class Paired(val connection: SavedConnection, val remote: CiderRemote) : SessionState
}

/**
 * Mantiene un único [CiderRemote] por conexión guardada, compartido por la UI
 * y el servicio de medios. Vive lo que vive el proceso.
 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class RemoteSession(
    private val http: HttpClient,
    private val store: ConnectionStore,
    private val cache: cider.remote.app.data.ContentCache,
    private val finder: PcFinder,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + LogUncaught)

    /** La app está a la vista (MainActivity entre onStart y onStop): con ella, se busca más a menudo. */
    @Volatile private var foreground = false

    private val _searching = MutableStateFlow(false)
    /** True mientras se busca el PC en la red (la IP pudo cambiar). */
    val searching: StateFlow<Boolean> = _searching.asStateFlow()

    private val _searchingShown = MutableStateFlow(false)
    /**
     * Las búsquedas que se enseñan en el miniplayer: la que pide el usuario y la primera al perder la conexión. Los
     * reintentos de cada 10 s van en silencio (con ellos el miniplayer alternaba "Buscando…" y "No se puede conectar"
     * sin parar; lo vio el usuario el 2026-12-02).
     */
    val searchingShown: StateFlow<Boolean> = _searchingShown.asStateFlow()

    val state: StateFlow<SessionState> = store.connection
        .distinctUntilChanged()
        .flatMapLatest { connection ->
            if (connection == null) flowOf<SessionState>(SessionState.NotPaired)
            else kotlinx.coroutines.flow.flow<SessionState> {
                val remoteScope = CoroutineScope(SupervisorJob() + Dispatchers.Default + LogUncaught)
                val remote = CiderRemote(
                    CiderApi(http, connection.endpoint, connection.token),
                    CiderEvents(http, connection.endpoint),
                    remoteScope,
                )
                remote.start()
                remoteScope.launch {
                    // Token revocado en Cider: volver a emparejar.
                    remote.signals.filterIsInstance<RemoteSignal.Unauthorized>().collect { store.clear() }
                }
                remoteScope.launch {
                    // Al perder la conexión: puede que el PC haya cambiado de IP. Buscarlo enseguida en
                    // la red con el mismo token (1 s de margen para cortes momentáneos) y, si aparece
                    // en otra dirección, reconectar ahí; si no, reintentar cada 10 s con la app a la
                    // vista y cada minuto en segundo plano.
                    // "Sin conexión" es todo lo que no sea Online: al reintentar, el socket alterna Connecting y
                    // Offline, y con solo Offline la búsqueda se reiniciaba en cada intento (y la primera, la que se
                    // enseña en el miniplayer, volvía a empezar una y otra vez).
                    remote.state.map { it.link !is Link.Online }.distinctUntilChanged().collectLatest { offline ->
                        if (!offline) return@collectLatest
                        delay(1_000)
                        var first = true
                        while (true) {
                            if (relocate(connection, shown = first)) return@collectLatest
                            first = false
                            delay(if (foreground) 10_000 else 60_000)
                        }
                    }
                }
                try {
                    emit(SessionState.Paired(connection, remote))
                    kotlinx.coroutines.awaitCancellation()
                } finally {
                    remoteScope.cancel()
                }
            }
        }
        .stateIn(scope, SharingStarted.Eagerly, SessionState.Loading)

    val remote: StateFlow<CiderRemote?> = state
        .map { (it as? SessionState.Paired)?.remote }
        .stateIn(scope, SharingStarted.Eagerly, null)

    /** Busca el PC y, si está en otra IP, la guarda. True si cambió de dirección. */
    private suspend fun relocate(connection: SavedConnection, shown: Boolean = true): Boolean {
        if (_searching.value) return false
        _searching.value = true
        if (shown) _searchingShown.value = true
        try {
            val host = finder.find(connection.endpoint.port, connection.token, preferred = connection.endpoint.host)
            if (host == null || host == connection.endpoint.host) return false
            store.save(connection.copy(endpoint = connection.endpoint.copy(host = host)))
            return true
        } finally {
            _searching.value = false
            _searchingShown.value = false
        }
    }

    /**
     * Al entrar en la app: si el PC no responde en la dirección guardada (p. ej. el teléfono o el
     * PC cambiaron de red mientras la app estaba cerrada), buscarlo sin esperar a que el socket
     * se dé por perdido.
     */
    fun onAppForeground() {
        foreground = true
        val paired = state.value as? SessionState.Paired ?: return
        val endpoint = paired.connection.endpoint
        // Lo que cambió con la app cerrada (otra canción, cola vaciada) sin esperar a un evento.
        paired.remote.refresh()
        scope.launch {
            if (finder.answers(endpoint.host, endpoint.port, paired.connection.token)) return@launch
            relocate(paired.connection)
        }
    }

    fun onAppBackground() {
        foreground = false
    }

    /** Buscar el PC ahora (menú ⋮). */
    // --- Temporizador de apagado ---
    private val _sleep = MutableStateFlow<SleepTimer?>(null)
    /** Temporizador activo (null si no hay): pausa Cider al acabar el tiempo o la canción. */
    val sleep: StateFlow<SleepTimer?> = _sleep.asStateFlow()
    private var sleepJob: kotlinx.coroutines.Job? = null

    /** [minutes] = 0 para "al acabar la canción"; null para quitarlo. */
    fun setSleepTimer(minutes: Int?) {
        sleepJob?.cancel()
        if (minutes == null) { _sleep.value = null; return }
        val timer = if (minutes > 0) SleepTimer(endsAtMs = System.currentTimeMillis() + minutes * 60_000L) else SleepTimer(endOfTrack = true)
        _sleep.value = timer
        sleepJob = scope.launch {
            val remote = (state.value as? SessionState.Paired)?.remote
            if (timer.endOfTrack) {
                // Pausa justo antes del final (si se esperara al cambio de canción sonaría un instante la siguiente);
                // si la canción cambia antes (siguiente a mano), pausa en ese momento.
                val startId = remote?.state?.value?.track?.playParams?.id
                while (true) {
                    kotlinx.coroutines.delay(400)
                    val r = (state.value as? SessionState.Paired)?.remote ?: continue
                    val p = r.state.value
                    val remaining = p.progress.durationSec - p.progress.positionNow()
                    val changed = p.track?.playParams?.id != startId
                    if ((p.isPlaying && p.progress.durationSec > 0 && remaining < 0.9) || changed) { r.pause(); break }
                }
            } else {
                kotlinx.coroutines.delay((timer.endsAtMs - System.currentTimeMillis()).coerceAtLeast(0))
                (state.value as? SessionState.Paired)?.remote?.pause()
            }
            _sleep.value = null
        }
    }

    fun searchNow() {
        val paired = state.value as? SessionState.Paired ?: return
        scope.launch { relocate(paired.connection) }
    }

    /** Cambiar la dirección a mano conservando el token (no hace falta volver a emparejar). */
    fun changeHost(host: String) {
        val paired = state.value as? SessionState.Paired ?: return
        val clean = host.trim()
        if (clean.isEmpty() || clean == paired.connection.endpoint.host) return
        scope.launch { store.save(paired.connection.copy(endpoint = paired.connection.endpoint.copy(host = clean))) }
    }

    /**
     * Vuelve a pedir permiso a Cider con [scopes] (para añadir `account`: favoritos y biblioteca) y, si se aprueba,
     * guarda el token nuevo con la misma dirección. Mientras no se apruebe sigue la conexión de siempre.
     */
    fun requestScopes(scopes: Set<cider.remote.Scope>, onResult: (cider.remote.PairingResult) -> Unit) {
        val paired = state.value as? SessionState.Paired ?: return
        scope.launch {
            val result = cider.remote.CiderPairing(http).request(paired.connection.endpoint, "Remote for Cider (Android)", scopes)
            if (result is cider.remote.PairingResult.Approved) store.save(paired.connection.copy(token = result.token))
            kotlinx.coroutines.withContext(Dispatchers.Main) { onResult(result) }
        }
    }

    fun save(connection: SavedConnection) {
        scope.launch { store.save(connection) }
    }

    fun forget() {
        scope.launch {
            (state.value as? SessionState.Paired)?.let { cache.clear(it.connection.endpoint.host) }
            store.clear()
        }
    }
}

/**
 * Un error sin capturar en una corrutina de la sesión o del remoto se anota en el registro en vez de cerrar la app
 * (lo vio la revisión de iOS: con `SupervisorJob` sin manejador, la excepción va al manejador del proceso y lo mata).
 */
internal val LogUncaught = kotlinx.coroutines.CoroutineExceptionHandler { _, e ->
    android.util.Log.e("RemoteSession", "Error sin capturar en una tarea de la sesión", e)
}
