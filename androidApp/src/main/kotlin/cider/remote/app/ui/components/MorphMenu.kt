package cider.remote.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import cider.remote.app.ui.Apple
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.shapes.RoundedRectangle
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** Forma del botón mientras su menú está abierto: escala y desplazamiento (px) alrededor de su centro. */
data class ButtonForm(val scale: Float, val dx: Float, val dy: Float) {
    companion object { val Rest = ButtonForm(1f, 0f, 0f) }
}

/**
 * Botón del que sale un menú de vidrio (por ahora el ⋮ de la cabecera). Quien lo aloja escribe dónde está el
 * botón en pantalla y dibuja el botón con [form] (leído al dibujar): mientras el menú se abre, el botón encoge
 * hasta una gota de 11 dp bajo el panel, y al cerrar vuelve a crecer con un rebote (iOS 27).
 */
@Stable
class MenuMorphAnchor {
    /** Rectángulo del botón (o de la cápsula) en píxeles de pantalla. */
    var bounds by mutableStateOf(Rect.Zero)
    /** Centro del icono del ⋮ (dentro de la cápsula, a la derecha), en píxeles de pantalla. */
    var pivot by mutableStateOf(Offset.Zero)
    /** Verdadero mientras el menú está a la vista. */
    var active by mutableStateOf(false)
    /**
     * Forma del botón (lo escribe el menú mientras está abierto). Es un estado: quien dibuja el botón la lee en su
     * bloque de capa y, si fuera un campo normal, ese bloque no se volvía a ejecutar al empezar el menú y el botón
     * se quedaba entero encima de la gota.
     */
    var form: () -> ButtonForm by mutableStateOf({ ButtonForm.Rest })
    /**
     * Copia del botón que el menú dibuja **en su propia ventana** mientras está a la vista (y mientras tanto
     * [replaced] es verdadero y el botón de verdad no se dibuja). Con el botón animándose en la ventana principal
     * y el panel en la del menú, las dos ventanas se redibujaban en cada fotograma por el mismo hilo de render:
     * al abrir se perdía el 34 % de los fotogramas del menú en vez del 13 %. Sin copia, se usa [form].
     */
    var replica: (@Composable () -> Unit)? = null
    var replaced by mutableStateOf(false)
        internal set
}

/** Si está, [GlassMenu] crece desde ese botón en vez de ser un `DropdownMenu`. */
val LocalMenuMorph = staticCompositionLocalOf<MenuMorphAnchor?> { null }

/**
 * Menú de vidrio que crece desde su botón, como los menús de botón de iOS 27. Valores medidos con una sonda por
 * fotograma en el simulador (docs/menus-vidrio-ios.md §12):
 * - el vidrio es un rectángulo interpolado en línea recta entre un círculo de 18 dp en el centro del botón y el
 *   panel final (esquina superior derecha sobre la del botón), con un solo muelle `spring(0.75, 321)` que rebasa
 *   ~3 %; la forma empieza redonda y su proporción pasa a la final con el mismo progreso;
 * - en el sentido de apertura se suma una caída de ~36 dp (pico a 110 ms);
 * - el botón no desaparece: es otra gota que encoge hasta 11 dp bajo el panel y al cerrar vuelve a crecer con un
 *   rebote de ~15 dp hacia arriba;
 * - el contenido no encoge con la gota: va a su tamaño, sigue a su centro y la forma lo recorta; se ve borroso
 *   enseguida, se amplía un 10 % (lente) y se enfoca en ~40 ms al llegar a su ancho;
 * - el cierre es otro muelle `spring(0.8, 165)` hasta el círculo de 18 dp dentro del botón, con caída de ~50 dp;
 * - el desenfoque del fondo dentro del vidrio sube con el tamaño. El resto de la pantalla no se oscurece.
 * Todo se lee al dibujar: forma y posición por el `layerBlock` del vidrio (no cambia su tamaño de diseño, que
 * rehace el desenfoque), radio por la lambda de la forma.
 */
@Composable
internal fun MorphMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    anchor: MenuMorphAnchor,
    width: Dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val lite = cider.remote.app.ui.Appearance.lite
    val density = LocalDensity.current
    val morph = remember { MorphState() }
    var shown by remember { mutableStateOf(false) }
    // La ventana del Popup tarda unos fotogramas en aparecer: la animación espera a que dibuje el primero
    // (si no, la gota salía ya crecida y caída).
    var drawn by remember { mutableStateOf(false) }
    LaunchedEffect(expanded) {
        if (expanded) {
            shown = true
            if (!drawn) androidx.compose.runtime.snapshotFlow { drawn }.first { it }
            anchor.active = true
            // La ventana del menú ya ha dibujado la copia del botón (en reposo, encima del de verdad): ahora se
            // puede esconder el de verdad sin que se note.
            if (!lite) { if (anchor.replica != null) anchor.replaced = true else anchor.form = { morph.buttonForm(anchor, density) } }
            morph.run(open = true, lite = lite)
        } else if (shown) {
            morph.run(open = false, lite = lite)
            // Primero vuelve el botón de verdad y, cuando ya se ha dibujado, se va la ventana con su copia.
            if (anchor.replaced) { anchor.replaced = false; repeat(2) { withFrameNanos { } } }
            shown = false
            drawn = false
            anchor.active = false
            anchor.form = { ButtonForm.Rest }
        }
    }
    DisposableEffect(Unit) { onDispose { anchor.active = false; anchor.replaced = false; anchor.form = { ButtonForm.Rest } } }
    if (!shown) return

    val glass = LocalGlassBackdrop.current
    val backdrop = glass?.takeUnless { lite }?.let { rememberSharedBackdrop(it) }
    val surface = if (Apple.colors.isDark) Color(0xFF121212).copy(alpha = 0.4f) else Color(0xFFFAFAFA).copy(alpha = 0.4f)
    val screenH = LocalConfiguration.current.screenHeightDp.dp
    // Posición de la raíz del Popup en pantalla, para pasar las coordenadas del botón a las suyas.
    var root by remember { mutableStateOf(Offset.Zero) }

    Popup(
        popupPositionProvider = TopLeftOfWindow,
        onDismissRequest = onDismiss,
        properties = PopupProperties(focusable = true, clippingEnabled = false),
    ) {
        Box(
            Modifier.fillMaxSize().onGloballyPositioned { root = it.positionOnScreen() }
                .drawWithContent { drawContent(); if (!drawn) drawn = true },
        ) {
            // Tocar fuera cierra (igual que elegir una fila); sin velo ni desenfoque: iOS no oscurece nada.
            Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { onDismiss() } })

            // El botón como segunda gota, en esta ventana (ver MenuMorphAnchor.replica). Debajo del panel.
            val replica = anchor.replica
            if (!lite && replica != null) Box(
                Modifier
                    .offset { val b = anchor.bounds; IntOffset((b.left - root.x).roundToInt(), (b.top - root.y).roundToInt()) }
                    .graphicsLayer {
                        val f = morph.buttonForm(anchor, this)
                        scaleX = f.scale; scaleY = f.scale
                        translationX = f.dx; translationY = f.dy
                    },
            ) {
                replica()
                // Tocarlo cierra el menú, como tocar fuera (la copia no atiende toques).
                Box(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures { onDismiss() } })
            }

            val corner = MenuCorner
            val panel = Modifier
                .offset {
                    val b = anchor.bounds
                    IntOffset((b.right - root.x).roundToInt() - width.roundToPx(), (b.top - root.y).roundToInt())
                }
                .width(width)
                .onSizeChanged { morph.panel = it }
            val layer: GraphicsLayerScope.() -> Unit = {
                val g = morph.geometry(anchor, this, lite)
                scaleX = g.sx; scaleY = g.sy
                translationX = g.dx; translationY = g.dy
                transformOrigin = TransformOrigin.Center
                alpha = morph.glassAlpha(this, lite)
                // Recorta el contenido (que va a su tamaño) con la forma de la gota.
                clip = true
                shape = RoundedCornerShape(morph.radius(corner, lite))
            }
            val shaped = if (backdrop != null) panel.drawBackdrop(
                backdrop = backdrop,
                shape = { RoundedRectangle(morph.radius(corner, lite)) },
                effects = {
                    vibrancy()
                    // El desenfoque del fondo sube con el tamaño de la gota (en iOS el fondo se transparenta al
                    // principio), en pocos pasos: cada cambio rehace el efecto.
                    blur(morph.backdropBlur(this).toPx())
                    lens(24.dp.toPx(), 24.dp.toPx())
                },
                highlight = { Highlight.Default },
                layerBlock = layer,
                onDrawSurface = { drawRect(surface) },
            ) else panel.graphicsLayer(layer)
                .shadow(12.dp, RoundedCornerShape(corner))
                .clip(RoundedCornerShape(corner))
                .background(Apple.colors.bar.copy(alpha = 1f))
            Box(shaped) {
                Column(
                    Modifier
                        .graphicsLayer {
                            alpha = morph.contentAlpha(lite)
                            // A su tamaño (escala inversa de la gota) con la lente, centrado en la gota.
                            val c = morph.contentScale(this, lite)
                            scaleX = c.first; scaleY = c.second
                            transformOrigin = TransformOrigin.Center
                            val px = if (lite || android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S) 0
                            else (morph.contentBlur(lite) * density.density).toInt() / 2 * 2
                            renderEffect = MenuBlur.of(px)
                            compositingStrategy = if (renderEffect == null) CompositingStrategy.ModulateAlpha else CompositingStrategy.Auto
                        }
                        .heightIn(max = screenH * 0.75f)
                        .verticalScroll(rememberScrollState())
                        .padding(vertical = 8.dp),
                    content = content,
                )
            }
        }
    }
}

/** Esquinas del panel en reposo (las de `GlassMenu`). */
private val MenuCorner = 22.dp

private object TopLeftOfWindow : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize) = IntOffset.Zero
}

private object MenuBlur {
    private val cache = HashMap<Int, androidx.compose.ui.graphics.RenderEffect>()
    fun of(px: Int) = if (px <= 0) null else cache.getOrPut(px) {
        android.graphics.RenderEffect.createBlurEffect(px.toFloat(), px.toFloat(), android.graphics.Shader.TileMode.DECAL).asComposeRenderEffect()
    }
}

/** Escala y desplazamiento del vidrio en un fotograma (alrededor del centro del panel). */
private class Geometry(val sx: Float, val sy: Float, val dx: Float, val dy: Float, val w: Float, val h: Float)

/**
 * Estado de la animación. `g` es la forma (0 = gota de 18 dp en el botón, 1 = panel): abre a 1 con
 * `spring(0.75, 321)` y cierra a 0 con `spring(0.8, 165)` desde donde esté (una interrupción no salta). La caída
 * y el rebote del botón son pares de muelles con la forma de `liquid_glass_widgets` (encajan con lo medido); el
 * reloj da los ms desde el inicio de la fase para la lente y los tiempos del contenido al cerrar.
 */
@Stable
private class MorphState {
    val g = Animatable(0f)
    private val a = Animatable(0f)
    private val b = Animatable(0f)
    private val c = Animatable(0f)
    private val d = Animatable(0f)
    var opening by mutableStateOf(true)
    /** Milisegundos desde el inicio de la fase. */
    var elapsed by mutableFloatStateOf(0f)
    /** Tamaño del panel sin transformar (px). */
    var panel by mutableStateOf(IntSize.Zero)

    suspend fun run(open: Boolean, lite: Boolean) = coroutineScope {
        // El reloj a 0 antes de cambiar de fase: con el de la apertura (en reposo, muy grande) el primer fotograma
        // del cierre dejaba el contenido a alfa 0 un instante.
        elapsed = 0f
        opening = open
        if (lite) {
            g.animateTo(if (open) 1f else 0f, tween(150))
            return@coroutineScope
        }
        a.snapTo(0f); b.snapTo(0f); c.snapTo(0f); d.snapTo(0f)
        val start = withFrameNanos { it }
        elapsed = 0f
        val clock = launch { while (true) withFrameNanos { elapsed = (it - start) / 1_000_000f } }
        val pulses = launch {
            if (open) {
                launch { a.animateTo(1f, spring(0.6f, 576f)) }
                b.animateTo(1f, spring(0.9f, 400f))
            } else {
                launch { a.animateTo(1f, spring(1f, 400f)) }
                launch { b.animateTo(1f, spring(1f, 576f)) }
                launch { c.animateTo(1f, spring(0.7f, 289f)) }
                d.animateTo(1f, spring(1f, 324f))
            }
        }
        g.animateTo(if (open) 1f else 0f, if (open) spring(0.75f, 321f) else spring(0.8f, 165f, visibilityThreshold = 0.002f))
        pulses.join()
        clock.cancel()
        elapsed = 1e4f
    }

    private fun smooth(x: Float): Float { val t = x.coerceIn(0f, 1f); return t * t * (3f - 2f * t) }
    private fun smooth(e0: Float, e1: Float, x: Float) = smooth((x - e0) / (e1 - e0))

    /** Caída en el sentido de apertura (px, hacia abajo): pulso de dos muelles. */
    private fun drift(den: Density): Float = with(den) {
        val hDp = panel.height.toDp().value
        if (opening) {
            // 36 dp con 4 filas, 23 con 2 (iOS); más altos, igual que 4.
            val amp = (23f + (36f - 23f) * ((hDp - 104f) / (250f - 104f)).coerceIn(0f, 1f)).dp.toPx()
            amp * (a.value - b.value) / 0.2865f
        } else {
            val amp = (25f + (50f - 25f) * ((hDp - 104f) / (250f - 104f)).coerceIn(0f, 1f)).dp.toPx()
            amp * a.value * (1f - b.value) / 0.2047f
        }
    }

    fun geometry(anchor: MenuMorphAnchor, den: Density, lite: Boolean): Geometry {
        val pw = panel.width.toFloat().coerceAtLeast(1f)
        val ph = panel.height.toFloat().coerceAtLeast(1f)
        val p = g.value
        if (lite) {
            val s = 0.95f + 0.05f * p
            return Geometry(s, s, 0f, 0f, pw * s, ph * s)
        }
        val start = with(den) { 18.dp.toPx() } * if (ph > pw) pw / ph else 1f
        val w = start + (pw - start) * p
        val h = w * (1f + (ph / pw - 1f) * p)
        // Centro de la gota: del centro del botón al del panel, en línea recta, más la caída.
        val b = anchor.bounds
        val panelCx = b.right - pw / 2f
        val panelCy = b.top + ph / 2f
        val dx = (b.center.x - panelCx) * (1f - p)
        val dy = (b.center.y - panelCy) * (1f - p) + drift(den)
        return Geometry(w / pw, h / ph, dx, dy, w, h)
    }

    /** El botón como segunda gota: encoge a 11 dp hacia el panel al abrir y vuelve con un rebote al cerrar. */
    fun buttonForm(anchor: MenuMorphAnchor, den: Density): ButtonForm = with(den) {
        val b = anchor.bounds
        val p = g.value.coerceIn(0f, 1.05f)
        val bw = b.width.coerceAtLeast(1f)
        val s = 1f + (11.dp.toPx() / bw - 1f) * p
        val panelCx = b.right - panel.width / 2f
        val panelCy = b.top + panel.height / 2f
        var dx = (panelCx - b.center.x) * 0.25f * p
        var dy = (panelCy - b.center.y) * 0.25f * p
        // Rebote al cerrar, hacia el lado contrario a la caída (arriba): pico ~15 dp hacia los 180 ms.
        if (!opening) dy -= 15.dp.toPx() * (c.value - d.value) / 0.1397f
        return ButtonForm(s, dx, dy)
    }

    /** Radio sin transformar: redondo de gota, a [corner] al llegar a tamaño completo (ligado a la forma). */
    fun radius(corner: Dp, lite: Boolean): Dp {
        if (lite) return corner
        val half = 200.dp // con la forma recortada a su lado menor, esto ya es un círculo
        // Al abrir: redonda hasta p ≈ 0,55 y cuadrada al llegar. Al cerrar: se redondea en el primer 45 % del recorrido.
        val rho = if (opening) 1f - smooth(0.55f, 1f, g.value) else smooth(0f, 0.45f, 1f - g.value)
        return corner + (half - corner) * rho
    }

    /** Al cerrar, la gota se borra al meterse en el botón (más pequeña que él). */
    fun glassAlpha(den: Density, lite: Boolean): Float {
        if (lite) return g.value.coerceIn(0f, 1f)
        if (opening) return 1f
        val pw = panel.width.toFloat(); val ph = panel.height.toFloat().coerceAtLeast(1f)
        val start = with(den) { 18.dp.toPx() } * if (ph > pw) pw / ph else 1f
        val w = start + (pw - start) * g.value
        val button = with(den) { 40.dp.toPx() }
        return ((w - start) / (button - start)).coerceIn(0f, 1f)
    }

    /** Desenfoque del fondo dentro del vidrio según el ancho de la gota (dp), en tres pasos. */
    fun backdropBlur(den: Density): Dp = with(den) {
        val w = (panel.width * g.value).toDp().value
        when {
            !opening -> 14.dp
            w < 120f -> 4.dp
            w < 220f -> 8.dp
            else -> 14.dp
        }
    }

    fun contentAlpha(lite: Boolean): Float {
        if (lite) return 1f
        return if (opening) smooth(0.15f, 0.6f, g.value) else 1f - smooth(0f, 100f, elapsed)
    }

    /** Escala del contenido: la inversa de la gota (va a su tamaño) por la lente. */
    fun contentScale(den: Density, lite: Boolean): Pair<Float, Float> {
        if (lite) return 1f to 1f
        val pw = panel.width.toFloat().coerceAtLeast(1f)
        val ph = panel.height.toFloat().coerceAtLeast(1f)
        val p = g.value
        val start = with(den) { 18.dp.toPx() } * if (ph > pw) pw / ph else 1f
        val w = (start + (pw - start) * p).coerceAtLeast(1f)
        val h = (w * (1f + (ph / pw - 1f) * p)).coerceAtLeast(1f)
        val lens = if (opening) 1f + 0.10f * (smooth(100f, 180f, elapsed) - smooth(180f, 300f, elapsed)) else 1f
        return (lens * pw / w) to (lens * ph / h)
    }

    /** Desenfoque del contenido en dp: borroso hasta llegar a su ancho y enfocado en ~40 ms. */
    fun contentBlur(lite: Boolean): Float {
        if (lite) return 0f
        return if (opening) 10f * (1f - smooth(0.93f, 1f, g.value))
        else 8f * smooth(0f, 50f, elapsed)
    }
}
