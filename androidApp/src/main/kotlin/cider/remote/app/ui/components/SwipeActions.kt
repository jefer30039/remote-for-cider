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
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.requireLayoutCoordinates
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
    val playNext = stringResource(R.string.action_play_next)
    val playLast = stringResource(R.string.action_play_last)

    val pill = with(density) { PillWidth.toPx() }
    val pillH = with(density) { PillHeight.toPx() }
    val start = with(density) { PillStart.toPx() }
    val gap = with(density) { PillGap.toPx() }
    val inset = with(density) { 9.dp.toPx() }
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

    /*
     * Rendimiento (2026-12-04, POCO F7): mientras se arrastra **solo cambian propiedades de capas** (traslación,
     * opacidad, escala y contorno de recorte), leídas en sus bloques; nada se recompone, se vuelve a medir ni se
     * vuelve a dibujar. Antes la fila se recomponía en cada fotograma y la página se volvía a grabar (hilo
     * principal 1,7 → 1,2 ms por fotograma).
     *
     * Lo que **no** baja es el hilo de render: el deslizamiento cuesta lo mismo que desplazar la lista. En HWUI,
     * una capa que dibuja por segunda vez un nodo del árbol (cada pieza de vidrio dibuja la página) recibe el daño
     * máximo en cada fotograma que viene del hilo principal, así que cualquier fotograma de la ventana rehace todo
     * el vidrio, cambie lo que cambie. Con toques inyectados el mismo gesto pierde el 2 % o el 30 % de los
     * fotogramas según la frecuencia de la CPU en ese momento, con el código de antes y con este.
     *
     * [live] es una precaución por si eso dejara de cumplirse: con la fila debajo de alguna pieza de vidrio (botones
     * de arriba, barra, miniplayer) cada fotograma invalida además el dibujo, para que el vidrio siga la fila.
     */
    // Anchos de las pastillas (px) según el desplazamiento.
    fun hole() = (offset.value - start - gap).coerceAtLeast(0f)
    fun firstWidth(): Float {
        val g = hole()
        if (!two) return g
        val next = (g - pill - gap).coerceIn(0f, pill)
        val normal = if (g <= pill + gap) minOf(g, pill) else g - gap - next
        return normal + (g - normal) * full.value
    }
    fun secondWidth(): Float = (hole() - pill - gap).coerceIn(0f, pill) * (1f - full.value)
    // Solo cambian al empezar y al acabar: las pastillas y la tapa de la fila no existen con la fila en su sitio.
    val revealed by remember { derivedStateOf { offset.value > 0.5f } }
    val moved by remember { derivedStateOf { offset.value > 0f } }
    val probe = remember { RowProbe() }
    var live by remember { mutableStateOf(false) }
    val topZone = with(density) { 132.dp.toPx() }
    val bottomZone = with(density) { 176.dp.toPx() }
    val cardFade = with(density) { 24.dp.toPx() }

    Box(
        modifier.fillMaxWidth().clipToBounds()
            .onSizeChanged { width = it.width }
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(playNext) { onPlayNext(); true },
                    CustomAccessibilityAction(playLast) { onPlayLast(); true },
                )
            },
    ) {
        // Pastillas, en el hueco que deja la fila: cada una es una caja del tamaño de la fila recortada por un
        // contorno de cápsula que crece con el desplazamiento.
        if (revealed) {
            if (two) {
                Pill(PlayLastColor, AppleIcons.PlayLast, playLast, pill, pillH, inset, { start }, { firstWidth() }, { 1f }) { run(onPlayLast) }
                Pill(PlayNextColor, AppleIcons.PlayNext, playNext, pill, pillH, inset, { start + firstWidth() + gap }, { secondWidth() }, { 1f - full.value }) { run(onPlayNext) }
            } else {
                Pill(PlayNextColor, AppleIcons.PlayNext, playNext, pill, pillH, inset, { start }, { firstWidth() }, { 1f }) { run(onPlayNext) }
            }
        }

        Box(
            Modifier.then(probe.modifier).graphicsLayer { translationX = offset.value.roundToInt().toFloat() }
                .draggable(
                    orientation = Orientation.Horizontal,
                    onDragStarted = {
                        if (offset.value < 1f) two = hasQueue()
                        live = probe.underGlass(topZone, bottomZone)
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
            // Tarjeta: la fila desplazada lleva un fondo blanco al 6 % con el lado izquierdo redondeado. En su capa:
            // lo que cambia es la opacidad.
            if (moved) Box(
                Modifier.matchParentSize()
                    .graphicsLayer {
                        alpha = (offset.value / cardFade).coerceIn(0f, 1f)
                        compositingStrategy = CompositingStrategy.ModulateAlpha
                    }
                    .drawBehind {
                        if (live) offset.value
                        drawRoundRect(
                            Color.White.copy(alpha = 0.06f), size = Size(size.width + size.height, size.height),
                            cornerRadius = CornerRadius(size.height / 2f),
                        )
                    },
            )
            content()
            // Abierta: tocar la fila la cierra en vez de reproducir.
            if (moved) Box(Modifier.matchParentSize().combinedClickableCompat(onClick = { settle(0f) }, ripple = false))
        }
    }
}

/** Dónde está la fila en la pantalla, preguntado solo al empezar a arrastrar (sin avisos de posición por fila). */
private class RowProbe {
    private var node: RowProbeNode? = null
    val modifier: Modifier = RowProbeElement(this)
    fun attach(n: RowProbeNode) { node = n }

    /** Si la fila queda (en parte) debajo de las piezas de vidrio de arriba o de abajo. Sin datos, se supone que sí. */
    fun underGlass(top: Float, bottom: Float): Boolean {
        val c = node?.takeIf { it.isAttached }?.requireLayoutCoordinates()?.takeIf { it.isAttached } ?: return true
        val y = c.positionInRoot().y
        return y < top || y + c.size.height > c.findRootCoordinates().size.height - bottom
    }
}

private class RowProbeNode : Modifier.Node()

private class RowProbeElement(private val probe: RowProbe) : ModifierNodeElement<RowProbeNode>() {
    override fun create() = RowProbeNode().also { probe.attach(it) }
    override fun update(node: RowProbeNode) { probe.attach(node) }
    override fun equals(other: Any?) = other is RowProbeElement && other.probe === probe
    override fun hashCode() = System.identityHashCode(probe)
}

/** Cápsula de [w] px de ancho que empieza en [x], centrada en el alto. */
private data class Capsule(val x: Float, val w: Float, val h: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val top = (size.height - h) / 2f
        return Outline.Rounded(RoundRect(x, top, x + w, top + h, CornerRadius(h / 2f)))
    }
}

/**
 * Una pastilla de [w] px de ancho (crece desde 0, con el alto en proporción hasta el máximo) que empieza en [x].
 * Ocupa toda la fila y se recorta con el contorno de la cápsula; el icono va en su centro. Solo atiende toques
 * dentro del contorno.
 */
@Composable
private fun BoxScope.Pill(
    color: Color, icon: androidx.compose.ui.graphics.vector.ImageVector, label: String,
    pill: Float, pillH: Float, inset: Float,
    x: () -> Float, w: () -> Float, alpha: () -> Float, onClick: () -> Unit,
) {
    Box(
        Modifier.matchParentSize()
            .graphicsLayer {
                val width = w().roundToInt().toFloat()
                val maxH = minOf(pillH, size.height - inset)
                this.alpha = if (width < 1f) 0f else alpha()
                clip = true
                shape = Capsule(x().roundToInt().toFloat(), width, minOf(maxH, width * (maxH / pill)).roundToInt().toFloat())
            }
            .background(color)
            .combinedClickableCompat(onClick = onClick),
    ) {
        Icon(
            icon, label, tint = Color.White,
            modifier = Modifier.align(Alignment.CenterStart).size(24.dp).graphicsLayer {
                val width = w()
                val a = ((width - pill * 0.35f) / (pill * 0.35f)).coerceIn(0f, 1f)
                translationX = x() + (width - size.width) / 2f
                this.alpha = a; scaleX = 0.6f + 0.4f * a; scaleY = scaleX
            },
        )
    }
}
