package cider.remote.app.ui.player

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitVerticalTouchSlopOrCancellation
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Posición de la hoja de reproducción, compartida por el miniplayer (deslizar hacia arriba la abre) y la propia
 * hoja (deslizar hacia abajo la cierra). [position] va de 0 (abierta) a 1 (cerrada, en el miniplayer).
 *
 * Transición de Apple Music en iOS 27 (grabación del usuario del 2026-12-05, medida por la sesión de iOS en
 * `~/cider-remote-encargos/animacion-reproductor-apple-music-ios/`): el miniplayer entero se convierte en el
 * reproductor. Con un avance p de 0 a 1 la tarjeta es un rectángulo redondeado cuyos cuatro bordes van en línea
 * recta del rectángulo del miniplayer ([mini]) a la pantalla; dentro va la hoja completa a escala uniforme
 * (alto de la tarjeta / alto de la pantalla), pegada arriba a la izquierda y recortada por la tarjeta. El fondo
 * empieza siendo el vidrio del miniplayer y pasa al de la hoja entre p 0,6 y 0,9; el texto y los botones del
 * miniplayer se quedan arriba de la tarjeta y se desvanecen; los controles de la hoja entran desde p 0,45; la
 * página de detrás solo se oscurece (0,22 · p). Al cerrar arrastrando, la hoja baja a tamaño completo siguiendo
 * al dedo ([drop]) y al soltar se encoge desde ahí hasta el miniplayer, con los controles fuera al instante.
 */
@Stable
class SheetState(initiallyOpen: Boolean, private val scope: CoroutineScope, private val flingPx: Float, private val density: Float) {
    /** Borde superior de la tarjeta: 0 = arriba del todo, 1 = en el miniplayer (al cerrar se pasa un poco y vuelve). */
    val position = Animatable(if (initiallyOpen) 0f else 1f)
    /**
     * Tamaño de la tarjeta: 0 = el del miniplayer, 1 = la pantalla. Al abrir y al arrastrar va a la par que
     * [position]; al cerrar va por su cuenta, sin rebote y algo más lenta (ver [close]).
     */
    val size = Animatable(if (initiallyOpen) 1f else 0f)
    /** Cuánto ha bajado la hoja abierta arrastrándola (px): va a tamaño completo hasta que se suelta. */
    val drop = Animatable(0f)
    /** Alto y ancho de la pantalla en px; los fija quien dibuja la hoja. */
    var height = 1f
    var width = 1f

    /** Rectángulo del miniplayer en reposo (coordenadas de la raíz): de ahí sale la tarjeta y ahí vuelve. */
    var mini: Rect? by mutableStateOf(null)
        private set

    fun measureMini(bounds: Rect) {
        val old = mini
        if (old == null || kotlin.math.abs(old.top - bounds.top) > 1.5f || kotlin.math.abs(old.left - bounds.left) > 1.5f ||
            kotlin.math.abs(old.width - bounds.width) > 1.5f || kotlin.math.abs(old.height - bounds.height) > 1.5f
        ) mini = bounds
    }

    /** Miniatura de la carátula en el miniplayer en reposo (coordenadas de la raíz): de ahí sale la carátula de la hoja. */
    var thumb: Rect? by mutableStateOf(null)
        private set

    fun measureThumb(bounds: Rect) {
        val old = thumb
        if (old == null || kotlin.math.abs(old.top - bounds.top) > 1.5f || kotlin.math.abs(old.left - bounds.left) > 1.5f ||
            kotlin.math.abs(old.width - bounds.width) > 1.5f
        ) thumb = bounds
    }

    /**
     * Vuelo de la carátula dentro de la tarjeta (0 = es la miniatura del miniplayer, 1 = está en su sitio de la hoja
     * a escala). Pedido por el usuario el 2026-12-05: la hoja a escala de iOS arranca con la carátula diminuta (y,
     * con portada animada, con una miniatura vertical) en lugar de la miniatura cuadrada, y el cambio se veía
     * brusco. Aquí la carátula sale de la miniatura tal cual —cuadrada, con la carátula fija fundiéndose con el
     * vídeo, como en la animación anterior ([rememberSheetFly])— y en el primer tramo del recorrido alcanza a la
     * hoja a escala; desde ahí todo va como en iOS.
     */
    val flight: Float get() = if (settledOpen) 1f else (progress / FlyEnd).coerceIn(0f, 1f)

    /** La miniatura del miniplayer vista desde dentro de la hoja a escala (sus coordenadas, ahora mismo). */
    fun thumbInSheet(): Rect? {
        // La miniatura rebota con la cápsula.
        val t = thumb?.translate(0f, overshoot()) ?: return null
        val c = card(); val k = scale(); val m = inset()
        return Rect((t.left - c.left - m) / k, (t.top - c.top - m) / k, (t.right - c.left - m) / k, (t.bottom - c.top - m) / k)
    }

    /** Encogiéndose hacia el miniplayer tras soltar o pulsar atrás: los controles se van al instante. */
    var collapsing by mutableStateOf(false)
        private set

    /** Recorrido del borde superior de la tarjeta en px (del miniplayer a arriba del todo): lo que sigue al dedo al abrir. */
    val distance: Float get() = (mini?.top ?: height).coerceAtLeast(1f)
    /** Borde superior: 0 = en el miniplayer, 1 = arriba (sin acotar: el muelle del cierre se pasa un poco del miniplayer). */
    val rawProgress: Float get() = 1f - position.value
    /** 0 = cerrada, 1 = abierta: el tamaño de la tarjeta, del que salen la escala de la hoja, los fundidos y el vuelo. */
    val progress: Float get() = size.value.coerceIn(0f, 1f)

    /**
     * La tarjeta ahora mismo, en px de la raíz: el borde superior va con [position] y el tamaño con [size]. A la
     * par (abrir, arrastrar), cada borde va en línea recta del miniplayer a la pantalla.
     */
    fun card(): Rect {
        val top = rawProgress
        val p = progress
        val d = drop.value
        val m = mini ?: Rect(0f, height, width, height)
        val y = m.top + (d - m.top) * top
        return Rect(
            m.left + (0f - m.left) * p,
            y,
            m.right + (width - m.right) * p,
            y + m.height + (height - m.height) * p,
        )
    }

    /** Cuánto se ha pasado la cápsula por debajo del miniplayer al cerrar (px). */
    fun overshoot(): Float {
        val raw = rawProgress
        val m = mini ?: return 0f
        return if (raw < 0f) -raw * (m.top - drop.value).coerceAtLeast(0f) else 0f
    }

    /**
     * Margen entre la tarjeta y la hoja que lleva dentro (px): en Apple Music la hoja a escala es un rectángulo
     * redondeado propio, metido ~10 pt en la tarjeta de vidrio al principio y a ras al llegar arriba (se ve con
     * portada animada, que es opaca: tira `01`, fotogramas 90–95).
     */
    fun inset(): Float = 10f * density * (1f - smooth((progress - 0.4f) / 0.6f))

    /** Escala del contenido de la hoja dentro de la tarjeta. */
    fun scale(): Float = ((card().height - 2f * inset()) / height).coerceAtLeast(0.001f)

    /** En reposo, abierta del todo: sin recorte ni escala. */
    val settledOpen: Boolean get() = position.value <= 0f && size.value >= 1f && drop.value == 0f &&
        !position.isRunning && !size.isRunning && !drop.isRunning

    /** Radio de las esquinas de la tarjeta (px): el de la cápsula del miniplayer al salir, ~40 dp al llegar arriba. */
    fun radius(): Float {
        val m = mini
        val end = 40f * density
        val start = m?.height?.div(2f) ?: end
        return start + (end - start) * progress
    }

    private fun smooth(x: Float): Float { val t = x.coerceIn(0f, 1f); return t * t * (3f - 2f * t) }

    /**
     * Opacidad del fondo de la hoja sobre el vidrio del miniplayer. En iOS pasa entre p 0,6 y 0,9 (y al encogerse,
     * en el último tercio), pero con el muelle eso son ~0,1 s y al usuario le pareció muy rápido («debería empezar
     * antes para verse más suave», 2026-12-05): aquí empieza casi al salir (p 0,15 → 0,9) y, al encogerse, desde p 0,6.
     * En modo rendimiento la tarjeta es una superficie lisa opaca y el cambio de color se nota mucho más (ahí lo vio
     * el usuario): dura todo el recorrido, desde el primer momento.
     */
    val backgroundAlpha: Float get() {
        val lite = cider.remote.app.ui.Appearance.lite
        return if (collapsing) smooth(progress / if (lite) 0.9f else 0.6f)
        else if (lite) smooth(progress / 0.9f) else smooth((progress - 0.15f) / 0.75f)
    }
    /** Opacidad de los controles de la hoja (la carátula va siempre opaca). */
    val contentAlpha: Float get() = if (collapsing) 0f else smooth((progress - 0.45f) / 0.4f)
    /** Opacidad del texto y los botones del miniplayer que van arriba de la tarjeta. */
    val miniAlpha: Float get() = if (collapsing) 1f - smooth((progress - 0.75f) / 0.2f) else 1f - smooth((progress - 0.4f) / 0.35f)
    /** Oscurecido de la página de debajo; al arrastrar la hoja hacia abajo casi no se oscurece. */
    val scrim: Float get() = 0.22f * progress * (1f - (drop.value / height).coerceIn(0f, 1f))

    /** Se dibuja mientras no esté del todo cerrada (también mientras el muelle se pasa del miniplayer). */
    val visible get() = position.value < 1f || position.isRunning || size.value > 0f || size.isRunning
    /** Abierta o yendo hacia abierta (para el botón atrás y para guardar el estado). */
    val isOpen get() = position.targetValue == 0f

    // Posición del dedo, al día aunque las animaciones vayan en corrutinas: al soltar
    // se decide con ella (position.value aún no ha recibido los últimos movimientos).
    private var target = position.value
    private var dropTarget = 0f
    /** El gesto en curso empezó con la hoja abierta: mueve [drop] y no la tarjeta. */
    private var dropping = false

    /**
     * Hoja compuesta de antemano: se pone al apoyar el dedo en el miniplayer, así la composición (40–70 ms) ocurre
     * antes de soltar y la tarjeta arranca en el mismo fotograma del toque. Si no se abre, se quita al poco.
     */
    var warm by mutableStateOf(false)
        private set
    private var cooling: kotlinx.coroutines.Job? = null

    fun warmUp() { cooling?.cancel(); warm = true }

    fun coolDownSoon() {
        cooling?.cancel()
        cooling = scope.launch { kotlinx.coroutines.delay(800); if (!visible) warm = false }
    }

    /** [tap]: abierta con un toque; si no, al soltar el dedo. */
    fun open(tap: Boolean = false) {
        target = 0f
        collapsing = false
        val composed = warm
        scope.launch {
            if (drop.value != 0f) launch { drop.animateTo(0f, Open) }
            // Sin componer de antemano, la hoja tarda 2–4 fotogramas en componerse: sin esperar, cuando por fin se
            // dibuja el muelle ya va muy avanzado.
            if (tap && !composed && position.value >= 1f) {
                position.snapTo(0.999f)
                size.snapTo(0.001f)
                repeat(2) { withFrameNanos { } }
            }
            launch { size.animateTo(1f, Open) }
            position.animateTo(0f, Open)
        }
    }

    /**
     * Cierra encogiéndose hasta el miniplayer desde donde esté (también desde abajo si se arrastró). Medido en el
     * vídeo de iOS, fotograma a fotograma (2026-12-05): el **borde superior** llega con un muelle de respuesta
     * ≈ 0,3 s y amortiguamiento ≈ 0,8, se pasa 8–12 pt por debajo del miniplayer y vuelve en ~0,2 s; el **tamaño**
     * va con un muelle sin rebote de ω ≈ 20 rad/s y llega más tarde: cuando el borde superior toca el miniplayer la
     * cápsula aún mide ~2,5 veces su alto (y es algo más ancha) y acaba de encogerse mientras rebota. Con los dos a
     * la par la cápsula llegaba ya a su tamaño y el rebote se veía rígido (lo dijo el usuario dos veces).
     * [released] solo cuenta para no reiniciar un cierre que ya va (atrás dos veces daba un tirón).
     */
    fun close(released: Boolean = false, velocity: Float = 0f) {
        if (!released && position.isRunning && position.targetValue == 1f) return
        target = 1f
        collapsing = true
        // Soltada con impulso hacia abajo, la tarjeta sale con esa velocidad (px/s → avance/s) y rebota más.
        val travel = ((mini?.top ?: height) - drop.value).coerceAtLeast(height * 0.2f)
        val push = (velocity / travel).coerceIn(0f, 4f)
        scope.launch {
            kotlinx.coroutines.coroutineScope {
                launch { size.animateTo(0f, Shrink) }
                position.animateTo(1f, Close, initialVelocity = push)
            }
            if (position.targetValue == 1f) {
                drop.snapTo(0f)
                dropTarget = 0f
                collapsing = false
            }
        }
    }

    fun dragBy(px: Float) {
        if (dropping) {
            dropTarget = (dropTarget + px).coerceAtLeast(0f)
            val to = dropTarget
            scope.launch { drop.snapTo(to) }
        } else {
            target = (target + px / distance).coerceIn(0f, 1f)
            val to = target
            scope.launch { position.snapTo(to); size.snapTo(1f - to) }
        }
    }

    fun startDrag() {
        target = position.value
        dropping = target < 0.5f && !collapsing
        dropTarget = drop.value
    }

    /**
     * Al soltar: un gesto rápido decide; si no, abierta se cierra tras bajar un 15 % de la pantalla y desde el
     * miniplayer se abre tras subir una quinta parte.
     */
    fun settle(velocity: Float) {
        if (dropping) {
            dropping = false
            when {
                velocity < -flingPx -> open()
                velocity > flingPx || dropTarget > height * 0.15f -> close(released = true, velocity = velocity)
                else -> { dropTarget = 0f; scope.launch { drop.animateTo(0f, Open) } }
            }
            return
        }
        when {
            velocity < -flingPx -> open()
            velocity > flingPx -> close(released = true)
            target < 0.8f -> open()
            else -> close(released = true)
        }
    }

    private companion object {
        /** Fracción del recorrido en la que la carátula ya ha alcanzado su sitio en la hoja a escala. */
        const val FlyEnd = 0.55f
        // Abrir: muelle sin rebote de ω ≈ 20 rad/s (98 % en ~0,29 s), medido en Apple Music.
        val Open = spring<Float>(dampingRatio = 1f, stiffness = 400f)
        // Cerrar: respuesta ≈ 0,3 s ((2π / 0,3)² ≈ 439) y amortiguamiento 0,8: se pasa un 1,5 % del recorrido (~12 dp
        // en un teléfono, los 8–12 pt medidos en iOS) y vuelve. Con 0,85 se pasaba 5 dp y casi no se veía.
        val Close = spring<Float>(dampingRatio = 0.8f, stiffness = 439f, visibilityThreshold = 0.0005f)
        // El tamaño al cerrar: sin rebote, ω ≈ 20 rad/s (queda un 9 % cuando el borde superior llega, un 1,7 % 0,1 s después).
        val Shrink = spring<Float>(dampingRatio = 1f, stiffness = 400f, visibilityThreshold = 0.0005f)
    }
}

@Composable
fun rememberSheetState(): SheetState {
    val scope = rememberCoroutineScope()
    val flingPx = with(LocalDensity.current) { 600.dp.toPx() }
    val density = LocalDensity.current.density
    return rememberSaveable(saver = Saver(save = { it.isOpen }, restore = { SheetState(it, scope, flingPx, density) })) {
        SheetState(false, scope, flingPx, density)
    }
}

/**
 * Arrastre vertical que mueve la hoja (en el miniplayer y en las zonas de la hoja
 * que no desplazan). No usa `draggable`: si la hoja tarda en componerse justo al
 * empezar el gesto, Android junta los movimientos con el de soltar y `draggable`
 * descarta ese último tramo (un deslizamiento rápido no abría la hoja). Aquí cuenta
 * también el movimiento que llega con el dedo al levantarse.
 */
fun Modifier.sheetDrag(sheet: SheetState): Modifier = pointerInput(sheet) {
    val tracker = VelocityTracker()
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        if (!sheet.visible) sheet.warmUp()
        try { followSheet(sheet, tracker, down) } finally { if (!sheet.isOpen) sheet.coolDownSoon() }
    }
}

private suspend fun androidx.compose.ui.input.pointer.AwaitPointerEventScope.followSheet(
    sheet: SheetState, tracker: VelocityTracker, down: androidx.compose.ui.input.pointer.PointerInputChange,
) {
    tracker.resetTracking()
    tracker.addPosition(down.uptimeMillis, down.position)
    val start = awaitVerticalTouchSlopOrCancellation(down.id) { change, overSlop ->
        change.consume()
        sheet.startDrag()
        sheet.dragBy(overSlop)
    } ?: return
    tracker.addPointerInputChange(start)
    val id = start.id
    var last = start
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == id } ?: break
        val dy = change.position.y - change.previousPosition.y
        if (dy != 0f) sheet.dragBy(dy)
        tracker.addPointerInputChange(change)
        change.consume()
        last = change
        if (!change.pressed) break
    }
    // Si el hilo se bloqueó, Android junta los movimientos con el de soltar y el
    // VelocityTracker da 0: entonces la velocidad media del gesto.
    val velocity = tracker.calculateVelocity().y.takeIf { it != 0f }
        ?: ((last.position.y - down.position.y) * 1000f / (last.uptimeMillis - down.uptimeMillis).coerceAtLeast(1)).toFloat()
    sheet.settle(velocity)
}
