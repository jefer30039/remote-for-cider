package cider.remote.app.ui.components

import cider.remote.app.R
import androidx.compose.ui.res.stringResource
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cider.remote.app.ui.AppleIcons
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/*
 * Medidas de Apple Music para iOS 27 (grabación del usuario, 2026-12-04; referencia en
 * ~/cider-remote-encargos/gestos-cancion-apple-music-ios/): pastillas de 58,5 × 43 dp, la primera a 10 dp
 * del borde, 11,5 dp entre pastillas y hasta la fila; colores medidos en el vídeo.
 */
private val PillWidth = 58.5.dp
private val PillHeight = 43.dp
private val PillStart = 10.dp
private val PillGap = 11.5.dp
private val PlayLastColor = Color(0xFFF57E2D)
private val PlayNextColor = Color(0xFF6465F8)
/**
 * Si hay algo **propio** detrás de la canción actual (encolado por el usuario o de la lista que suena). Las
 * sugerencias de la reproducción automática (`source == "radio"`) no cuentan: con solo ellas Apple Music trata la
 * cola como vacía (grabación del usuario, 2026-12-04). Sin cola propia, "al final" sería lo mismo que "a
 * continuación": al deslizar solo sale la morada (que es la que se ejecuta deslizando del todo) y el menú de
 * canción no enseña "al final" (regla del usuario: «si la cola está vacía la opción predeterminada es la morada»).
 * Lo mantiene [OwnQueueWatcher]; se relee también tras añadir algo.
 */
object OwnQueue {
    var hasItems by mutableStateOf(false)
        private set

    suspend fun refresh(remote: cider.remote.CiderRemote) {
        val next = runCatching {
            val pos = remote.api.queuePosition().position
            remote.api.queue(offset = pos + 1, limit = 30).first.items
        }.getOrNull() ?: return
        hasItems = next.any { it.source != "radio" }
    }

    /** Tras añadir a la cola: Cider responde antes de que el elemento esté dentro. */
    fun refreshSoon(scope: kotlinx.coroutines.CoroutineScope, remote: cider.remote.CiderRemote) {
        scope.launch { kotlinx.coroutines.delay(900); refresh(remote) }
    }
}

/** Lee la cola al conectar y cada vez que Cider avisa de un cambio de cola o de canción. */
@Composable
fun OwnQueueWatcher(remote: cider.remote.CiderRemote) {
    androidx.compose.runtime.LaunchedEffect(remote) {
        OwnQueue.refresh(remote)
        remote.signals.collect {
            if (it is cider.remote.RemoteSignal.QueueChanged || it is cider.remote.RemoteSignal.TrackChanged) {
                kotlinx.coroutines.delay(300)
                OwnQueue.refresh(remote)
            }
        }
    }
}

/** Pasado el reposo, la fila sigue al dedo a la mitad (Apple, ~1/4; con 1/4 habría que empezar en el borde, donde Android tiene el gesto de atrás). */
private const val Resistance = 0.5f

/**
 * Deslizar una canción a la derecha, como Apple Music en iOS: a la izquierda aparecen dos pastillas,
 * "Reproducir al final" (naranja) y "Reproducir a continuación" (morado), que crecen con el desplazamiento;
 * la fila se convierte en una tarjeta redondeada (blanco al 6 %) que se desplaza entera. Al soltar con un
 * deslizamiento corto se queda abierta para tocar una acción; deslizar más allá de la mitad estira la
 * naranja sobre todo el hueco y soltar ahí la ejecuta. Sin nada detrás en la cola ([hasQueue] falso) solo
 * sale la morada. Las dos acciones también están disponibles para lectores de pantalla.
 */
@Composable
fun SwipeQueueActions(
    onPlayNext: () -> Unit,
    onPlayLast: () -> Unit,
    modifier: Modifier = Modifier,
    hasQueue: () -> Boolean = { OwnQueue.hasItems },
    content: @Composable () -> Unit,
) {
    val density = LocalDensity.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val offset = remember { Animatable(0f) }
    // Recorrido del dedo (sin resistencia) y si la naranja ocupa todo el hueco (0..1, animado).
    var drag by remember { mutableStateOf(0f) }
    val full = remember { Animatable(0f) }
    var two by remember { mutableStateOf(true) }
    var width by remember { mutableIntStateOf(0) }
    var height by remember { mutableIntStateOf(0) }
    val playNext = stringResource(R.string.action_play_next)
    val playLast = stringResource(R.string.action_play_last)

    val pill = with(density) { PillWidth.toPx() }
    val pillH = with(density) { PillHeight.toPx() }
    val start = with(density) { PillStart.toPx() }
    val gap = with(density) { PillGap.toPx() }
    // Reposo abierto: 150 dp con dos pastillas, 80 dp con una. Funciones: [two] cambia al empezar a arrastrar.
    fun rest() = if (two) start + 2 * pill + 2 * gap else start + pill + gap
    fun fullAt() = maxOf(width * 0.5f, rest() + pill)

    fun settle(target: Float) = scope.launch {
        drag = target
        if (target == 0f) full.animateTo(0f, tween(150))
        offset.animateTo(target, spring(stiffness = 600f, dampingRatio = 0.9f))
    }
    fun run(action: () -> Unit) {
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        action()
        settle(0f)
    }
    val fullAction = { if (two) onPlayLast() else onPlayNext() }

    Box(
        modifier.fillMaxWidth().clipToBounds()
            .onSizeChanged { width = it.width; height = it.height }
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(playNext) { onPlayNext(); true },
                    CustomAccessibilityAction(playLast) { onPlayLast(); true },
                )
            },
    ) {
        // Pastillas, en el hueco que deja la fila. Medidas en px, leídas en composición: solo esta fila
        // se recompone mientras se arrastra.
        val o = offset.value
        if (o > 0.5f && height > 0) {
            val g = (o - start - gap).coerceAtLeast(0f)
            val f = full.value
            val maxH = minOf(pillH, height - with(density) { 9.dp.toPx() })
            if (two) {
                val nextW = (g - pill - gap).coerceIn(0f, pill)
                val lastNormal = if (g <= pill + gap) minOf(g, pill) else g - gap - nextW
                val lastW = lastNormal + (g - lastNormal) * f
                Pill(start, lastW, maxH, pill, PlayLastColor, AppleIcons.PlayLast, playLast, height) { run(onPlayLast) }
                if (f < 1f && nextW > 0f) Pill(
                    start + lastW + gap, nextW * (1f - f), maxH, pill, PlayNextColor, AppleIcons.PlayNext, playNext, height,
                    alpha = 1f - f,
                ) { run(onPlayNext) }
            } else {
                Pill(start, g, maxH, pill, PlayNextColor, AppleIcons.PlayNext, playNext, height) { run(onPlayNext) }
            }
        }

        Box(
            Modifier.offset { IntOffset(offset.value.roundToInt(), 0) }
                // Tarjeta: la fila desplazada lleva un fondo blanco al 6 % con el lado izquierdo redondeado.
                .drawBehind {
                    val v = offset.value
                    if (v > 0.5f) {
                        val a = (v / (24.dp.toPx())).coerceIn(0f, 1f)
                        drawRoundRect(
                            Color.White.copy(alpha = 0.06f * a), size = Size(size.width + size.height, size.height),
                            cornerRadius = CornerRadius(size.height / 2f),
                        )
                    }
                }
                .draggable(
                    orientation = Orientation.Horizontal,
                    onDragStarted = {
                        if (offset.value < 1f) two = hasQueue()
                        drag = offset.value.let { if (it <= rest()) it else rest() + (it - rest()) / Resistance }
                    },
                    state = rememberDraggableState { delta ->
                        drag = (drag + delta).coerceAtLeast(0f)
                        val target = if (drag <= rest()) drag else rest() + (drag - rest()) * Resistance
                        val wasFull = full.targetValue > 0.5f
                        val isFull = target > fullAt()
                        if (isFull != wasFull) {
                            if (isFull) haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            scope.launch { full.animateTo(if (isFull) 1f else 0f, tween(160)) }
                        }
                        scope.launch { offset.snapTo(target) }
                    },
                    onDragStopped = { velocity ->
                        val v = offset.value
                        when {
                            full.targetValue > 0.5f -> run(fullAction)
                            velocity > 800f && v > 12f -> settle(rest())
                            velocity < -800f -> settle(0f)
                            v > rest() / 2f -> settle(rest())
                            else -> settle(0f)
                        }
                    },
                ),
        ) {
            content()
            // Abierta: tocar la fila la cierra en vez de reproducir.
            if (offset.value > 0f) Box(Modifier.matchParentSize().combinedClickableCompat(onClick = { settle(0f) }, ripple = false))
        }
    }
}

/** Una pastilla de [w] px de ancho (crece desde 0), centrada en el alto de la fila. */
@Composable
private fun Pill(
    x: Float, w: Float, maxH: Float, pill: Float, color: Color,
    icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, rowHeight: Int,
    alpha: Float = 1f, onClick: () -> Unit,
) {
    if (w < 1f) return
    val density = LocalDensity.current
    val h = minOf(maxH, w * (maxH / pill))
    val iconAlpha = ((w - pill * 0.35f) / (pill * 0.35f)).coerceIn(0f, 1f)
    with(density) {
        Box(
            Modifier
                .offset { IntOffset(x.roundToInt(), ((rowHeight - h) / 2f).roundToInt()) }
                .size(w.toDp(), h.toDp())
                .graphicsLayer { this.alpha = alpha }
                .clip(CircleShape)
                .background(color)
                .combinedClickableCompat(onClick = onClick),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                icon, label, tint = Color.White,
                modifier = Modifier.size(24.dp).graphicsLayer { this.alpha = iconAlpha; scaleX = 0.6f + 0.4f * iconAlpha; scaleY = scaleX },
            )
        }
    }
}
