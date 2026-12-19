package cider.remote.app.playback

import android.net.Uri
import android.os.Looper
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import cider.remote.CiderRemote
import cider.remote.Link
import cider.remote.PlayerState
import cider.remote.model.RepeatMode
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import cider.remote.app.data.PcVolume
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeSource
import android.util.Log

/**
 * Player de Media3 que no reproduce nada: refleja el estado de Cider para la
 * notificación y la pantalla de bloqueo, y reenvía los comandos.
 *
 * Truco: la lista tiene siempre [anterior, actual, siguiente] como marcadores,
 * para que Media3 muestre y despache los botones de anterior/siguiente.
 */
@OptIn(UnstableApi::class, ExperimentalCoroutinesApi::class)
class RemotePlayer(
    looper: Looper,
    remoteFlow: StateFlow<CiderRemote?>,
) : SimpleBasePlayer(looper) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate + cider.remote.app.session.LogUncaught)
    private var remote: CiderRemote? = null
    private var current: PlayerState? = null
    private var startedPlayingAt: TimeSource.Monotonic.ValueTimeMark? = null

    init {
        scope.launch {
            remoteFlow
                .flatMapLatest { r -> r?.state?.map { r to it } ?: flowOf(null) }
                .collect { pair ->
                    val wasPlaying = current?.isPlaying == true
                    remote = pair?.first
                    current = pair?.second
                    if (!wasPlaying && current?.isPlaying == true) startedPlayingAt = TimeSource.Monotonic.markNow()
                    invalidateState()
                }
        }
        // Teclas de volumen hacia la computadora: su volumen se relee cada pocos segundos (también cambia desde la
        // propia computadora) y cada cambio se refleja en el panel de volumen del sistema.
        scope.launch {
            // Solo con Cider conectado: sin conexión el servicio tampoco respondería.
            val online = remoteFlow.flatMapLatest { r ->
                r?.state?.map { st -> r.takeIf { st.link is Link.Online } }?.distinctUntilChanged() ?: flowOf(null)
            }
            kotlinx.coroutines.flow.combine(online, PcVolume.keysControlPc) { r, on -> r?.takeIf { on } }
                .collectLatest { r -> if (r != null) PcVolume.watch(r.api, PC_POLL_MS) }
        }
        scope.launch {
            kotlinx.coroutines.flow.combine(PcVolume.keysControlPc, PcVolume.state) { on, v -> on to v }
                .collect { invalidateState() }
        }
    }

    /** Volumen de la computadora si las teclas la controlan y su puente lo da; si no, null (volumen de Cider). */
    private fun pcVolume(): cider.remote.SystemVolume? = PcVolume.state.value?.takeIf { PcVolume.keysControlPc.value }

    override fun getState(): State {
        val s = current
        val track = s?.track
        // Radio en directo: sin anterior/siguiente ni barra de tiempo (como la hoja; iOS la marca como emisión en vivo).
        val live = track?.isLive == true
        val builder = State.Builder()
            .setAvailableCommands(if (live) LIVE_COMMANDS else COMMANDS)
            .setDeviceInfo(DEVICE_INFO)
        if (s == null || track == null) {
            return builder.setPlaybackState(Player.STATE_IDLE).build()
        }
        val durationUs = (s.progress.durationSec * 1_000_000).toLong().takeIf { it > 0 } ?: androidx.media3.common.C.TIME_UNSET
        val metadata = MediaMetadata.Builder()
            .setTitle(track.name)
            .setArtist(track.artistName)
            .setAlbumTitle(track.albumName)
            .setArtworkUri(track.artwork?.sized(600)?.let(Uri::parse))
            .setIsPlayable(true)
            .setIsBrowsable(false)
            .build()
        val currentItem = MediaItemData.Builder("actual:${track.playParams?.id ?: track.name}")
            .setMediaItem(MediaItem.Builder().setMediaId(track.playParams?.id ?: track.name).setMediaMetadata(metadata).build())
            .setDurationUs(if (live) androidx.media3.common.C.TIME_UNSET else durationUs)
            .setIsSeekable(!live)
            .apply { if (live) setIsDynamic(true).setLiveConfiguration(MediaItem.LiveConfiguration.UNSET) }
            .build()
        val progress = s.progress
        val playing = progress.playing && s.link is Link.Online
        return builder
            .setPlaylist(if (live) listOf(currentItem) else listOf(placeholder("anterior"), currentItem, placeholder("siguiente")))
            .setCurrentMediaItemIndex(if (live) 0 else 1)
            .setPlaybackState(Player.STATE_READY)
            .setPlayWhenReady(playing, Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE)
            .setContentPositionMs { if (live) 0L else (progress.positionNow() * 1000).toLong() }
            .setRepeatMode(
                when (s.repeat) {
                    RepeatMode.None -> Player.REPEAT_MODE_OFF
                    RepeatMode.One -> Player.REPEAT_MODE_ONE
                    RepeatMode.All -> Player.REPEAT_MODE_ALL
                },
            )
            .setShuffleModeEnabled(s.shuffle)
            .setDeviceVolume(pcVolume()?.let { if (it.muted) 0 else it.volume } ?: (s.volume * MAX_VOLUME).roundToInt())
            .build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        val r = remote
        // HyperOS (systemui y com.milink.service) pausa nuestra sesión ~10 ms después
        // de que otra empiece a sonar; con Zorin/KDE Connect esa otra es el mismo
        // Cider, así que obedecer lo pausaría. Nadie pausa a mano tan rápido.
        val justStarted = startedPlayingAt?.elapsedNow()?.let { it < AUTO_PAUSE_WINDOW } == true
        if (!playWhenReady && justStarted) {
            Log.i(TAG, "Pausa ignorada: llegó justo después de empezar a sonar")
            return Futures.immediateVoidFuture()
        }
        if (r != null && playWhenReady != current?.isPlaying) r.togglePlay()
        return Futures.immediateVoidFuture()
    }

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
        val r = remote ?: return Futures.immediateVoidFuture()
        when (seekCommand) {
            Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> r.next()
            Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> r.previous()
            else -> if (mediaItemIndex == 1 || mediaItemIndex == androidx.media3.common.C.INDEX_UNSET) {
                r.seek(positionMs.coerceAtLeast(0) / 1000.0)
            }
        }
        return Futures.immediateVoidFuture()
    }

    override fun handleSetRepeatMode(repeatMode: Int): ListenableFuture<*> {
        val r = remote ?: return Futures.immediateVoidFuture()
        val target = when (repeatMode) {
            Player.REPEAT_MODE_ONE -> RepeatMode.One
            Player.REPEAT_MODE_ALL -> RepeatMode.All
            else -> RepeatMode.None
        }
        r.setRepeat(target)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean): ListenableFuture<*> {
        if (current?.shuffle != shuffleModeEnabled) remote?.toggleShuffle()
        return Futures.immediateVoidFuture()
    }

    override fun handleSetDeviceVolume(deviceVolume: Int, flags: Int): ListenableFuture<*> {
        // El panel de volumen de HyperOS, al aparecer por una tecla, anima su barra desde el último valor que
        // tenía guardado hasta el nuevo y manda cada paso de esa animación como si se arrastrara: con un valor
        // viejo, subir el volumen podía acabar bajándolo (46 % → tecla arriba → 41 %, visto en el registro de
        // MiuiSystemUI). Tras una tecla se ignoran esos valores durante la animación.
        if (lastKeyStep?.let { it.elapsedNow() < PANEL_ECHO_WINDOW } == true) return Futures.immediateVoidFuture()
        val r = remote ?: return Futures.immediateVoidFuture()
        val v = deviceVolume.coerceIn(0, MAX_VOLUME)
        if (pcVolume() != null) PcVolume.set(r.api, v) else r.setVolume(v / MAX_VOLUME.toDouble())
        return Futures.immediateVoidFuture()
    }

    /** Última pulsación de una tecla de volumen (ver [handleSetDeviceVolume]). */
    private var lastKeyStep: kotlin.time.TimeSource.Monotonic.ValueTimeMark? = null
    /** Volumen pedido con la última tecla: la siguiente parte de él aunque Cider aún no lo haya confirmado. */
    private var pendingVolume: Int? = null

    override fun handleIncreaseDeviceVolume(flags: Int): ListenableFuture<*> = stepVolume(+1)

    override fun handleDecreaseDeviceVolume(flags: Int): ListenableFuture<*> = stepVolume(-1)

    private fun stepVolume(direction: Int): ListenableFuture<*> {
        val r = remote ?: return Futures.immediateVoidFuture()
        val pc = pcVolume()
        val confirmed = pc?.volume ?: ((current?.volume ?: 0.0) * MAX_VOLUME).roundToInt()
        // Pulsaciones seguidas: desde lo que se pidió, no desde lo que Cider ha confirmado hasta ahora.
        val now = pendingVolume?.takeIf { lastKeyStep?.let { it.elapsedNow() < PANEL_ECHO_WINDOW } == true } ?: confirmed
        val next = (now + direction * VOLUME_STEP).coerceIn(0, MAX_VOLUME)
        lastKeyStep = kotlin.time.TimeSource.Monotonic.markNow()
        pendingVolume = next
        if (pc != null) PcVolume.set(r.api, next) else r.setVolume(next / MAX_VOLUME.toDouble())
        return Futures.immediateVoidFuture()
    }

    override fun handleRelease(): ListenableFuture<*> {
        scope.cancel()
        return Futures.immediateVoidFuture()
    }

    private fun placeholder(uid: String) = MediaItemData.Builder(uid)
        .setMediaItem(MediaItem.Builder().setMediaId(uid).build())
        .build()

    private companion object {
        const val TAG = "RemotePlayer"
        val AUTO_PAUSE_WINDOW = 1500.milliseconds
        const val MAX_VOLUME = 100
        const val VOLUME_STEP = 5
        /** Lo que dura la animación de la barra del panel de volumen de HyperOS tras una tecla. */
        val PANEL_ECHO_WINDOW = 900.milliseconds
        /** Cada cuánto se relee el volumen de la computadora con las teclas apuntando a ella. */
        const val PC_POLL_MS = 4_000L

        val DEVICE_INFO: DeviceInfo = DeviceInfo.Builder(DeviceInfo.PLAYBACK_TYPE_REMOTE)
            .setMinVolume(0)
            .setMaxVolume(MAX_VOLUME)
            .build()

        val COMMANDS: Player.Commands = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE,
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_METADATA,
            Player.COMMAND_GET_TIMELINE,
            Player.COMMAND_SET_REPEAT_MODE,
            Player.COMMAND_SET_SHUFFLE_MODE,
            Player.COMMAND_GET_DEVICE_VOLUME,
            Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
            Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
        ).build()

        /** Radio en directo: solo reproducir/detener y volumen. */
        val LIVE_COMMANDS: Player.Commands = COMMANDS.buildUpon().removeAll(
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_SET_REPEAT_MODE,
            Player.COMMAND_SET_SHUFFLE_MODE,
        ).build()
    }
}
