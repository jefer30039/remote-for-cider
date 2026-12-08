package cider.remote

import cider.remote.model.PlaybackSnapshot
import cider.remote.model.PlaybackTimeEvent
import cider.remote.model.QueueTrack
import cider.remote.model.RepeatMode
import cider.remote.model.Track
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlin.time.TimeSource

/** Posición conocida en un instante; se interpola mientras suena. */
data class Progress(
    val positionSec: Double = 0.0,
    val durationSec: Double = 0.0,
    val playing: Boolean = false,
    val rate: Double = 1.0,
    val sampledAt: TimeSource.Monotonic.ValueTimeMark = TimeSource.Monotonic.markNow(),
) {
    fun positionNow(): Double {
        if (!playing) return positionSec
        val elapsed = sampledAt.elapsedNow().inWholeMilliseconds / 1000.0
        val p = positionSec + elapsed * rate
        return if (durationSec > 0) p.coerceAtMost(durationSec) else p
    }
}

sealed interface Link {
    data object Connecting : Link
    data object Online : Link
    data class Offline(val reason: String?) : Link
}

data class PlayerState(
    val link: Link = Link.Connecting,
    val track: Track? = null,
    val progress: Progress = Progress(),
    val volume: Double = 1.0,
    val repeat: RepeatMode = RepeatMode.None,
    val shuffle: Boolean = false,
    val autoplay: Boolean = false,
    val inLibrary: Boolean? = null,
    val inFavorites: Boolean? = null,
    val queuePosition: Int = 0,
    val queueTotal: Int = 0,
    /**
     * Suena una emisora que Cider aún no sabe nombrar: al ponerla pasa ~20–35 s sin canción (`nowPlaying: null`)
     * o con la anterior congelada, mientras se oye la radio. La app enseña «Radio en directo» en vez de «Nada
     * sonando» (pedido del usuario, 2026-12-08). Va siempre con `track == null`.
     */
    val liveGap: Boolean = false,
) {
    val isPlaying: Boolean get() = progress.playing
}

/** Señales para que la UI recargue datos (p. ej. la cola). */
sealed interface RemoteSignal {
    data object QueueChanged : RemoteSignal
    data object TrackChanged : RemoteSignal
    data class Unauthorized(val error: CiderException) : RemoteSignal
}

/**
 * Estado en vivo de un Cider: snapshot REST al conectar + eventos del socket.
 * Los comandos actualizan el estado de forma optimista; el socket lo corrige.
 */
class CiderRemote(
    val api: CiderApi,
    private val events: CiderEvents,
    private val scope: CoroutineScope,
) {
    private val _state = MutableStateFlow(PlayerState())
    val state: StateFlow<PlayerState> = _state.asStateFlow()

    private val _signals = MutableSharedFlow<RemoteSignal>(extraBufferCapacity = 8)
    val signals: SharedFlow<RemoteSignal> = _signals.asSharedFlow()

    private val volumeRequests = Channel<Double>(Channel.CONFLATED)
    private var job: Job? = null

    fun start() {
        if (job != null) return
        job = scope.launch {
            launch {
                // El último valor gana: el slider puede mandar muchos seguidos.
                volumeRequests.consumeAsFlow().collect { v -> runCommand { api.setVolume(v) } }
            }
            launch {
                // En pausa Cider no manda nada, ni siquiera si la cola se vacía o cambia la canción desde
                // otro sitio (probado con clear-queue: ningún evento). Se relee el estado cada 15 s; sonando
                // no hace falta (llega el tiempo cada segundo).
                while (true) {
                    delay(15_000)
                    val s = _state.value
                    if (s.link == Link.Online && !s.isPlaying) loadSnapshot()
                }
            }
            events.stream().collect { item ->
                when (item) {
                    is CiderEvents.Item.State -> onSocketState(item.state)
                    // Un evento con una forma inesperada no debe tirar la app: se ignora.
                    is CiderEvents.Item.Event -> try {
                        onEvent(item.event)
                    } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        println("CiderRemote: evento ${item.event.type} ignorado: $e")
                    }
                }
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
    }

    private var queueJob: Job? = null

    /**
     * Reproduce [type]/[id] y encola detrás [following] (pares tipo/id) **en orden**.
     * Cider responde a add-next/add-later sin esperar al frontend y las inserciones acaban en
     * cualquier orden (probado: dos add-later seguidos quedaron invertidos), así que se añade
     * de una en una esperando a que la cola crezca. add-later deja cada canción detrás de las
     * ya encoladas y por delante de las sugerencias automáticas, así el orden es el natural y
     * progresivo: si el usuario salta enseguida, ya está la siguiente. Se interrumpe si
     * mientras tanto se cambia de canción a una ajena a la lista.
     */
    fun playThenQueue(type: String, id: String, following: List<Pair<String, String>>) {
        queueJob?.cancel()
        queueJob = scope.launch {
            runCommand { api.playItem(type, id) }
            // Todo se comprueba leyendo la cola, no now-playing: a los pocos segundos Cider pasa a
            // informar ahí el id de catálogo de la canción en vez del de biblioteca (i.…), mientras
            // que los elementos de la cola conservan el id con el que se pidieron.
            val expected = HashSet<String>().apply { add(id) }
            suspend fun slice(limit: Int) = runCatching { api.queue(offset = api.queuePosition().position, limit = limit).first.items }.getOrNull()
            if (!waitFor(3000) { slice(1)?.firstOrNull()?.track?.isRequest(id) == true }) { println("playThenQueue: no empezó $id"); return@launch }
            for ((index, pair) in following.withIndex()) {
                val (t, i) = pair
                val current = slice(1)?.firstOrNull()?.track
                if (current != null && expected.none { current.isRequest(it) }) return@launch  // el usuario puso otra cosa
                runCatching { api.queueAddLater(t, i) }.getOrElse { println("playThenQueue: add-later falló $it"); return@launch }
                expected.add(i)
                // Esperar a verla en la cola (el total crece también con las sugerencias automáticas).
                if (!waitFor(3000) { slice(index + 3)?.any { it.track.isRequest(i) } ?: false }) println("playThenQueue: $i no apareció en la cola")
            }
        }
    }

    /**
     * Si este elemento de la cola es la canción pedida con [id]. Las canciones de álbumes de la
     * biblioteca (`i.…`) conservan su id en la cola, pero las de playlists de la biblioteca llegan
     * como `a.<id de catálogo>` y Cider las pone en la cola con el id de catálogo: comparando solo el
     * id, la primera nunca "empezaba" y no se encolaba nada (Cider rellenaba con sus sugerencias).
     */
    private fun QueueTrack.isRequest(id: String): Boolean {
        val catalog = id.removePrefix("a.")
        return this.id == id || this.id == catalog || attributes?.playParams?.catalogId == catalog
    }

    private suspend fun waitFor(timeoutMs: Long, condition: suspend () -> Boolean): Boolean {
        val start = TimeSource.Monotonic.markNow()
        while (!condition()) {
            if (start.elapsedNow().inWholeMilliseconds > timeoutMs) return false
            delay(120)
        }
        return true
    }

    /** Vuelve a pedir el snapshot completo. */
    fun refresh() {
        scope.launch { loadSnapshot() }
    }

    // --- Comandos ---
    fun togglePlay() {
        val playing = !_state.value.isPlaying
        _state.update { it.copy(progress = it.progress.rebased(playing = playing)) }
        launchCommand { if (playing) api.play() else api.pause() }
    }

    /** Pausa (el temporizador de apagado): si ya está en pausa, no hace nada. */
    fun pause() {
        if (!_state.value.isPlaying) return
        _state.update { it.copy(progress = it.progress.rebased(playing = false)) }
        launchCommand { api.pause() }
    }

    fun next() = launchCommand { api.next() }
    fun previous() = launchCommand { api.previous() }

    fun seek(seconds: Double) {
        _state.update { it.copy(progress = it.progress.copy(positionSec = seconds, sampledAt = TimeSource.Monotonic.markNow())) }
        launchCommand { api.seek(seconds) }
    }

    fun setVolume(volume: Double) {
        _state.update { it.copy(volume = volume) }
        volumeRequests.trySend(volume)
    }

    fun cycleRepeat() = setRepeat(
        when (_state.value.repeat) {
            RepeatMode.None -> RepeatMode.All
            RepeatMode.All -> RepeatMode.One
            RepeatMode.One -> RepeatMode.None
        },
    )

    fun setRepeat(mode: RepeatMode) {
        _state.update { it.copy(repeat = mode) }
        launchCommand { api.setRepeat(mode) }
    }

    fun toggleShuffle() {
        val next = !_state.value.shuffle
        _state.update { it.copy(shuffle = next) }
        launchCommand { api.setShuffle(next) }
    }

    /**
     * "Borrar" de la cola: vacía lo que viene después sin cortar la canción que suena. Se usa
     * `DELETE /queue`; si Cider se llevara también la actual, se vuelve a poner en el mismo segundo
     * (y en pausa si lo estaba). Sin probar contra Cider todavía (2026-11-18).
     */
    @Throws(Throwable::class)
    suspend fun clearUpNext() {
        val before = _state.value
        val params = before.track?.playParams
        val position = before.progress.positionNow()
        val wasPlaying = before.isPlaying
        api.queueClear()
        if (params == null) return
        kotlinx.coroutines.delay(800)
        val now = runCatching { api.playback() }.getOrNull()
        val same = now?.nowPlaying?.let { it.name.isNotBlank() && (it.playParams?.id == params.id || it.playParams?.catalogId == params.id || it.playParams?.id == params.catalogId) } == true
        if (same) return
        val type = when {
            params.id.startsWith("i.") || params.id.startsWith("l.") -> "library-songs"
            else -> "songs"
        }
        api.playItem(type, params.id)
        // Cider tarda en cargar la canción: el seek de antes de que suene no se aplica.
        repeat(10) {
            kotlinx.coroutines.delay(400)
            if (runCatching { api.playback().nowPlaying?.name }.getOrNull()?.isNotBlank() == true) {
                api.seek(position)
                if (!wasPlaying) api.pause()
                return
            }
        }
    }

    fun toggleInLibrary() {
        val inLibrary = _state.value.inLibrary ?: return
        _state.update { it.copy(inLibrary = !inLibrary) }
        launchCommand { if (inLibrary) api.removeNowPlayingFromLibrary() else api.addNowPlayingToLibrary() }
    }

    fun toggleLove() {
        val loved = _state.value.inFavorites == true
        _state.update { it.copy(inFavorites = !loved) }
        launchCommand { if (loved) api.clearRating() else api.love() }
    }

    private fun launchCommand(block: suspend () -> Unit) {
        scope.launch { runCommand(block) }
    }

    private suspend fun runCommand(block: suspend () -> Unit) {
        try {
            block()
        } catch (e: CiderException) {
            if (e.isUnauthorized) _signals.emit(RemoteSignal.Unauthorized(e))
            loadSnapshot()
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Sin red: el socket marcará Offline y al volver se resincroniza.
        }
    }

    // --- Entrada ---
    private suspend fun onSocketState(socket: SocketState) {
        when (socket) {
            SocketState.Connecting -> _state.update {
                if (it.link is Link.Online) it else it.copy(link = Link.Connecting)
            }
            SocketState.Connected -> {
                _state.update { it.copy(link = Link.Online) }
                loadSnapshot()
            }
            is SocketState.Disconnected -> _state.update {
                it.copy(
                    link = Link.Offline(socket.cause?.message),
                    progress = it.progress.rebased(playing = false),
                    liveGap = false,
                )
            }
        }
    }

    private suspend fun loadSnapshot() {
        try {
            val snap = api.playback()
            val status = runCatching { api.nowPlayingStatus() }.getOrNull()
            val queue = runCatching { api.queuePosition() }.getOrNull()
            // En el hueco de una emisora el resumen puede seguir dando la canción de antes: no se vuelve a ella.
            val stale = snap.nowPlaying != null && _state.value.liveGap &&
                snap.nowPlaying.playParams?.id == gapStaleId
            _state.update {
                // Solo sigue «en vivo» lo que ya lo estaba; marcarlo de nuevo lo decide verifyLive.
                val wasLive = it.track?.onLiveRadio == true || it.liveGap
                val next = if (stale) it.copy(progress = it.progress.rebased(playing = snap.isPlaying)) else
                    it.applySnapshot(snap).copy(liveGap = it.liveGap && snap.nowPlaying == null)
                next.copy(
                    inLibrary = status?.inLibrary ?: snap.nowPlaying?.inLibrary,
                    queuePosition = queue?.position ?: it.queuePosition,
                    queueTotal = queue?.total ?: it.queueTotal,
                ).markedLive(canMark = wasLive)
            }
            if (snap.nowPlaying != null && !stale) verifyLive()
            if (snap.nowPlaying == null && snap.isPlaying) verifyGap()
        } catch (e: CiderException) {
            if (e.isUnauthorized) _signals.emit(RemoteSignal.Unauthorized(e))
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (_: Throwable) {
        }
    }

    private var liveJob: Job? = null

    /**
     * Al cambiar de canción el evento de la cola puede llegar después (o no llegar): se vuelve a mirar el total
     * un momento después para no dejar marcada como radio una canción normal, ni al revés.
     */
    private fun verifyLive() {
        liveJob?.cancel()
        liveJob = scope.launch {
            delay(1_200)
            val first = runCatching { api.queuePosition().total }.getOrNull() ?: return@launch
            if (first > 0) {
                _state.update { it.copy(queueTotal = first).markedLive(canMark = false) }
                return@launch
            }
            // Cola vacía: puede ser una emisora o que Cider aún no haya llenado la cola de lo que se acaba de
            // poner (desde «Nada sonando» salía «en vivo» un momento, lo vio el usuario el 2026-12-07). Se
            // marca solo si sigue vacía un rato después.
            delay(1_500)
            val second = runCatching { api.queuePosition().total }.getOrNull() ?: return@launch
            _state.update { it.copy(queueTotal = second).markedLive(canMark = second == 0) }
        }
    }

    private var gapJob: Job? = null
    /** Id de la canción congelada que se quitó al entrar en el hueco (el resumen la puede seguir dando). */
    private var gapStaleId: String? = null
    /** Duración del último evento de tiempo: en el hueco de una emisora es 0 aunque la canción tenga duración. */
    private var lastEventDuration: Double? = null
    private var lastGapCheck: TimeSource.Monotonic.ValueTimeMark? = null

    /**
     * ¿Suena una emisora sin canción conocida? Se mira un momento después (al poner una canción desde «Nada
     * sonando» hay un instante sin canción y con la cola vacía) y solo si la cola sigue vacía y Cider sigue
     * sonando: una canción normal siempre está en la cola.
     */
    private fun verifyGap() {
        if (_state.value.liveGap || gapJob?.isActive == true) return
        // Como mucho una comprobación cada 5 s (los eventos de tiempo llegan cada segundo).
        lastGapCheck?.let { if (it.elapsedNow().inWholeMilliseconds < 5_000) return }
        lastGapCheck = TimeSource.Monotonic.markNow()
        gapJob = scope.launch {
            delay(1_500)
            val total = runCatching { api.queuePosition().total }.getOrNull() ?: return@launch
            val snap = runCatching { api.playback() }.getOrNull() ?: return@launch
            if (total != 0 || !snap.isPlaying) return@launch
            val np = snap.nowPlaying
            val frozen = np != null && lastEventDuration == 0.0 && np.durationInMillis > 0 &&
                np.playParams?.id?.startsWith("live:") != true
            if (np != null && !frozen) return@launch
            gapStaleId = np?.playParams?.id
            _state.update {
                if (it.link != Link.Online) it else it.copy(
                    track = null, liveGap = true, queuePosition = 0, queueTotal = 0,
                    inLibrary = null, inFavorites = null,
                    progress = it.progress.rebased(playing = true).copy(durationSec = 0.0),
                )
            }
            _signals.emit(RemoteSignal.TrackChanged)
        }
    }

    private fun endGap(s: PlayerState) = if (s.liveGap) s.copy(liveGap = false) else s

    private suspend fun onEvent(event: RawEvent) {
        val data = event.data
        when (event.type) {
            "playbackStatus.playbackTimeDidChange" -> {
                val t = CiderJson.decodeFromJsonElement<PlaybackTimeEvent>(data)
                lastEventDuration = t.currentPlaybackDuration
                // Duración 0 sonando algo que no es de una emisora: puede ser una emisora arrancando (sin
                // canción, o con la de antes congelada; en ese caso Cider no manda ningún otro evento).
                val cur = _state.value.track
                if (t.isPlaying && t.currentPlaybackDuration == 0.0 && !_state.value.liveGap &&
                    (cur == null || (cur.durationInMillis > 0 && cur.playParams?.id?.startsWith("live:") != true))
                ) verifyGap()
                _state.update {
                    it.copy(progress = Progress(
                        positionSec = t.currentPlaybackTime,
                        durationSec = t.currentPlaybackDuration,
                        playing = t.isPlaying,
                        rate = t.anchor?.rate ?: it.progress.rate,
                    ))
                }
            }
            "playbackStatus.nowPlayingItemDidChange" -> {
                val track = CiderJson.decodeFromJsonElement<Track>(data)
                // Sin canción (cola vaciada): Cider manda atributos vacíos; el resumen da `nowPlaying: null`.
                if (track.name.isBlank()) { loadSnapshot(); return }
                _state.update {
                    // Cambio de canción dentro de una emisora: sigue en vivo sin esperar. Si no, lo decide
                    // verifyLive (la cola que conoce la app puede ser vieja: la de «Nada sonando», 0).
                    val wasLive = it.track?.onLiveRadio == true || it.liveGap
                    it.copy(
                        track = track,
                        liveGap = false,
                        inLibrary = track.inLibrary,
                        inFavorites = (data as? JsonObject)?.get("inFavorites")?.jsonPrimitive?.booleanOrNull,
                        progress = Progress(durationSec = track.durationInMillis / 1000.0, playing = it.isPlaying),
                    ).markedLive(canMark = wasLive)
                }
                _signals.emit(RemoteSignal.TrackChanged)
                verifyLive()
            }
            "playbackStatus.playbackStateDidChange" -> {
                val obj = data as? JsonObject ?: return
                val stateName = obj["state"]?.jsonPrimitive?.content
                // Parado: puede que ya no haya canción (cola vaciada); el resumen lo dice.
                if (stateName == "stopped") { _state.update(::endGap); loadSnapshot(); return }
                val playing = stateName == "playing"
                val anchor = obj["anchor"] as? JsonObject
                val position = anchor?.get("currentTime")?.jsonPrimitive?.doubleOrNull
                _state.update {
                    it.copy(progress = it.progress.rebased(playing = playing).let { p ->
                        if (position != null) p.copy(positionSec = position) else p
                    })
                }
            }
            "playbackStatus.nowPlayingStatusDidChange" -> {
                val obj = data as? JsonObject ?: return
                _state.update {
                    it.copy(
                        inLibrary = obj["inLibrary"]?.jsonPrimitive?.booleanOrNull ?: it.inLibrary,
                        inFavorites = obj["inFavorites"]?.jsonPrimitive?.booleanOrNull ?: it.inFavorites,
                    )
                }
            }
            "playerStatus.volumeDidChange" ->
                (data as? JsonPrimitive)?.doubleOrNull?.let { v -> _state.update { it.copy(volume = v) } }
            "playerStatus.repeatModeDidChange" ->
                (data as? JsonPrimitive)?.intOrNull?.let { m ->
                    _state.update { it.copy(repeat = RepeatMode.entries.getOrElse(m) { RepeatMode.None }) }
                }
            "playerStatus.shuffleModeDidChange" ->
                (data as? JsonPrimitive)?.intOrNull?.let { m -> _state.update { it.copy(shuffle = m == 1) } }
            "queueStatus.queueChanged" -> {
                val obj = data as? JsonObject ?: return
                _state.update {
                    it.copy(
                        queuePosition = obj["position"]?.jsonPrimitive?.intOrNull ?: it.queuePosition,
                        queueTotal = obj["total"]?.jsonPrimitive?.intOrNull ?: it.queueTotal,
                    ).markedLive(canMark = false).let { s -> if (s.queueTotal > 0) endGap(s) else s }
                }
                // Cola vacía: la canción actual también se fue (el miniplayer pasa a "Nada sonando").
                if (obj["total"]?.jsonPrimitive?.intOrNull == 0) loadSnapshot()
                _signals.emit(RemoteSignal.QueueChanged)
            }
        }
    }
}

/**
 * Radio en directo con una canción sonando: Cider la da como una canción normal y la cola está vacía (una canción
 * normal siempre está en la cola). Visto el 2026-12-07 con la cola en `position 0, total 0`.
 * Con [canMark] falso solo se quita la marca: al borrar la cola (`DELETE /queue`) llega `queueChanged` con total 0
 * mientras la app aún tiene la canción de antes, y la marcaba «en vivo» ~2 s hasta que el resumen decía que ya no
 * hay canción (visto el mismo día). Ese caso lo decide `loadSnapshot`, que lee la cola y la canción a la vez.
 */
private fun PlayerState.markedLive(canMark: Boolean = true): PlayerState {
    val t = track ?: return this
    val live = queueTotal == 0 && t.name.isNotBlank() && t.durationInMillis > 0 && (canMark || t.onLiveRadio)
    return if (t.onLiveRadio == live) this else copy(track = t.copy(onLiveRadio = live))
}

private fun Progress.rebased(playing: Boolean) =
    copy(positionSec = positionNow(), playing = playing, sampledAt = TimeSource.Monotonic.markNow())

private fun PlayerState.applySnapshot(s: PlaybackSnapshot) = copy(
    track = s.nowPlaying,
    progress = Progress(
        positionSec = s.time?.currentTime ?: 0.0,
        durationSec = s.time?.duration ?: ((s.nowPlaying?.durationInMillis ?: 0) / 1000.0),
        playing = s.isPlaying,
        rate = s.rate,
    ),
    volume = s.volume,
    repeat = s.repeatMode,
    shuffle = s.shuffleMode,
    autoplay = s.autoplay,
)
