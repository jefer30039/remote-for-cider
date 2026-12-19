package cider.remote.app.data

import android.content.Context
import android.content.SharedPreferences
import cider.remote.CiderApi
import cider.remote.SystemVolume
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Volumen de la computadora (no el de Cider), a través del servicio auxiliar del puente (`/system-volume`, puerto
 * 10769; hoy solo en Linux). Lo comparten el menú del equipo de la hoja y [cider.remote.app.playback.RemotePlayer]
 * (teclas de volumen cuando [keysControlPc] está activado).
 *
 * [state] es null mientras no se sabe o si el puente de esa computadora no lo tiene: entonces el menú no enseña nada
 * y las teclas siguen moviendo el volumen de Cider aunque el interruptor esté activado.
 */
object PcVolume {
    private lateinit var prefs: SharedPreferences
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate + cider.remote.app.session.LogUncaught)

    private val _keysControlPc = MutableStateFlow(false)
    /** Las teclas de volumen del teléfono mueven el volumen de la computadora en vez del de Cider. */
    val keysControlPc: StateFlow<Boolean> = _keysControlPc.asStateFlow()

    private val _state = MutableStateFlow<SystemVolume?>(null)
    val state: StateFlow<SystemVolume?> = _state.asStateFlow()

    /** De qué computadora es [state]: al cambiar de conexión se olvida. */
    private var owner: CiderApi? = null
    private val lock = Mutex()

    /** Último volumen pedido; se mandan en orden y saltando los intermedios (arrastrar la barra, teclas seguidas). */
    private val wanted = MutableStateFlow<Pair<CiderApi, Int>?>(null)
    private var sending = 0

    fun init(context: Context) {
        prefs = context.getSharedPreferences("volumen_pc", Context.MODE_PRIVATE)
        _keysControlPc.value = prefs.getBoolean("teclas", false)
        scope.launch {
            wanted.filterNotNull().conflate().collect { (api, volume) ->
                sending++
                val result = runCatching { api.setSystemVolume(volume = volume) }.getOrNull()
                sending--
                // Mientras quede otro pedido detrás, se conserva el valor optimista.
                if (owner === api && wanted.value?.second == volume) result?.let { _state.value = it }
            }
        }
    }

    fun setKeysControlPc(on: Boolean) {
        _keysControlPc.value = on
        prefs.edit().putBoolean("teclas", on).apply()
    }

    private fun own(api: CiderApi) {
        if (owner !== api) {
            owner = api
            _state.value = null
        }
    }

    /** Vuelve a leer el volumen; null si esa computadora no lo da. */
    suspend fun refresh(api: CiderApi): SystemVolume? = lock.withLock {
        own(api)
        val read = runCatching { api.systemVolume() }
        // Con un cambio en camino, la lectura podría ser anterior a él: no pisar el valor optimista.
        if (owner === api && sending == 0) _state.value = read.getOrNull()
        _state.value
    }

    /** Relee cada [periodMs] mientras dure la corrutina (menú abierto, teclas activadas). */
    suspend fun watch(api: CiderApi, periodMs: Long) {
        while (true) {
            refresh(api)
            delay(periodMs)
        }
    }

    /** Pide un volumen (0–100) y lo enseña al momento; mover el volumen quita el silencio en la computadora. */
    fun set(api: CiderApi, volume: Int) {
        own(api)
        val v = volume.coerceIn(0, 100)
        _state.value = (_state.value ?: SystemVolume(v)).copy(volume = v, muted = false)
        wanted.value = api to v
    }
}
