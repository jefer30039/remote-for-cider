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
import kotlinx.coroutines.flow.first
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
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
import kotlinx.coroutines.launch
import kotlin.math.pow
import kotlin.math.roundToInt

/**
 * Botón del que sale un menú de vidrio (por ahora el ⋮ de la cabecera). Quien lo aloja escribe dónde está el
 * botón en pantalla; mientras el menú está a la vista, [active] es verdadero y el botón no se dibuja (el menú
 * sale de él y lo tapa, como en iOS).
 */
@Stable
class MenuMorphAnchor {
    /** Rectángulo del botón (o de la cápsula) en píxeles de pantalla. */
    var bounds by mutableStateOf(Rect.Zero)
    /** Centro del icono del que crece el menú, en píxeles de pantalla. */
    var pivot by mutableStateOf(Offset.Zero)
    /** Lado del botón (el círculo del ⋮), para el tamaño de la gota inicial. */
    var buttonSize: Dp = 40.dp
    var active by mutableStateOf(false)
}

/** Si está, [GlassMenu] crece desde ese botón en vez de ser un `DropdownMenu`. */
val LocalMenuMorph = staticCompositionLocalOf<MenuMorphAnchor?> { null }

/**
 * Menú de vidrio que crece desde su botón, como los menús de botón de iOS 26/27 (docs/menus-vidrio-ios.md,
 * medido fotograma a fotograma en el simulador de iOS 27 y con las curvas de `liquid_glass_widgets`):
 * - el panel final (esquina superior derecha sobre la del botón) se escala entero alrededor del centro del
 *   icono: el primer fotograma es un círculo del tamaño del botón encima de él;
 * - crece redondo y cayendo (hasta ~60 dp hacia los 130 ms), sube, se cuadra y rebasa un poco;
 * - el contenido llega tenue, borroso y algo ampliado, y se enfoca hacia los 180–230 ms;
 * - al cerrar (más rápido, no es la inversa) encoge hacia el mismo punto redondeándose y cayendo, con el
 *   contenido apagándose desde el principio, y el vidrio se disuelve al final en el botón.
 * El fondo no se oscurece. Todo se lee al dibujar o al colocar: escala por el `layerBlock` del vidrio (no cambia
 * su tamaño, que rehace el desenfoque), caída con `offset {}` (colocación: el vidrio lee bien lo de detrás).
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
    val morph = remember { MorphState() }
    var shown by remember { mutableStateOf(false) }
    // La ventana del Popup tarda unos fotogramas en aparecer: la animación (y esconder el botón) espera a que
    // dibuje su primer fotograma; si no, el botón desaparecía ~80 ms antes y la burbuja salía ya caída.
    var drawn by remember { mutableStateOf(false) }
    LaunchedEffect(expanded) {
        if (expanded) {
            shown = true
            if (!drawn) androidx.compose.runtime.snapshotFlow { drawn }.first { it }
            anchor.active = true
            morph.run(open = true, lite = lite)
        } else if (shown) {
            morph.run(open = false, lite = lite)
            shown = false
            drawn = false
            anchor.active = false
        }
    }
    DisposableEffect(Unit) { onDispose { anchor.active = false } }
    if (!shown) return

    val glass = LocalGlassBackdrop.current
    val backdrop = glass?.takeUnless { lite }?.let { rememberSharedBackdrop(it) }
    val surface = if (Apple.colors.isDark) Color(0xFF121212).copy(alpha = 0.4f) else Color(0xFFFAFAFA).copy(alpha = 0.4f)
    val density = LocalDensity.current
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
            // Tocar fuera cierra; sin velo ni desenfoque (iOS no oscurece nada).
            Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { onDismiss() } })

            val corner = MenuCorner
            val panel = Modifier
                .offset {
                    val b = anchor.bounds
                    IntOffset(
                        (b.right - root.x).roundToInt() - width.roundToPx(),
                        (b.top - root.y).roundToInt() + if (lite) 0 else morph.drift(this).roundToInt(),
                    )
                }
                .width(width)
                .onSizeChanged { with(density) { morph.halfSide = minOf(it.width, it.height).toDp() / 2 } }
            val layer: GraphicsLayerScope.() -> Unit = {
                val b = anchor.bounds
                val w = size.width.coerceAtLeast(1f); val h = size.height.coerceAtLeast(1f)
                val s0 = anchor.buttonSize.toPx() / w
                val s = morph.scale(s0, lite)
                scaleX = s; scaleY = s
                // Centro del icono dentro del panel (sin escalar).
                val px = anchor.pivot.x - (b.right - w)
                val py = anchor.pivot.y - b.top
                transformOrigin = TransformOrigin((px / w).coerceIn(0f, 1f), (py / h).coerceIn(0f, 1f))
                // Es el mismo vidrio del botón que cambia de forma: pequeño, el panel va centrado en el icono (si no,
                // al escalar alrededor del icono la gota quedaba abajo a la izquierda y parecía otra pieza que
                // aparecía al desaparecer el botón). Se suelta a medida que crece y vuelve al encoger al cerrar.
                if (!lite) {
                    val held = 1f - ((s - s0) / (1f - s0)).coerceIn(0f, 1f)
                    translationX = -(w / 2f - px) * s * held
                    translationY = -(h / 2f - py) * s * held
                }
                alpha = morph.glassAlpha(lite)
            }
            val shaped = if (backdrop != null) panel.drawBackdrop(
                backdrop = backdrop,
                shape = { RoundedRectangle(morph.radius(corner, lite)) },
                effects = {
                    vibrancy()
                    blur(14.dp.toPx())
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
                            val c = morph.contentAlpha(lite)
                            alpha = c
                            val x = morph.contentScale(lite)
                            scaleX = x; scaleY = x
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

/**
 * Estado de la animación: progreso `raw` (abrir 0→1, cerrar 1→0), la pareja de muelles de la caída y un reloj
 * con los ms desde que empezó la fase (radio y contenido al abrir van por tiempo). Curvas de
 * docs/menus-vidrio-ios.md §6 (stiffness = ω₀², dampingRatio = ζ).
 */
@Stable
private class MorphState {
    val raw = Animatable(0f)
    private val a = Animatable(0f)
    private val b = Animatable(0f)
    var opening by mutableStateOf(true)
    /** Medio lado menor del panel (sin escalar): con ese radio la forma es un círculo. */
    var halfSide by mutableStateOf(125.dp)
    /** Milisegundos desde el inicio de la fase; muy grande con el menú abierto en reposo y 0 antes de abrir. */
    var elapsed by mutableFloatStateOf(0f)

    suspend fun run(open: Boolean, lite: Boolean) = coroutineScope {
        opening = open
        a.snapTo(0f); b.snapTo(0f)
        if (lite) {
            raw.animateTo(if (open) 1f else 0f, tween(150))
            return@coroutineScope
        }
        val start = withFrameNanos { it }
        elapsed = 0f
        val clock = launch { while (true) withFrameNanos { elapsed = (it - start) / 1_000_000f } }
        val drift = launch {
            if (open) {
                launch { a.animateTo(1f, spring(0.6f, 576f)) }
                b.animateTo(1f, spring(0.9f, 400f))
            } else {
                launch { a.animateTo(1f, spring(1f, 400f)) }
                b.animateTo(1f, spring(1f, 576f))
            }
        }
        raw.animateTo(if (open) 1f else 0f, if (open) spring(0.76f, 289f) else spring(0.86f, 324f, visibilityThreshold = 0.01f))
        if (open) drift.join() else drift.cancel()
        clock.cancel()
        // Abierto: todo en reposo. Cerrado: listo para la próxima apertura (gota sin contenido).
        if (open) elapsed = 1e4f else { opening = true; elapsed = 0f; a.snapTo(0f); b.snapTo(0f) }
    }

    /** Escala del panel; [s0] = lado del botón / ancho del panel. */
    fun scale(s0: Float, lite: Boolean): Float {
        val r = raw.value
        if (lite) return 0.95f + 0.05f * r
        return if (opening) s0 + (1f - s0) * r.coerceAtLeast(0f).pow(0.55f)
        else 0.2f + 0.8f * r.coerceAtLeast(0f)
    }

    /** Caída del panel (px, hacia abajo): pulso de dos muelles, que se apaga a los ~400 ms. */
    fun drift(d: androidx.compose.ui.unit.Density): Float = with(d) {
        if (opening) 60.dp.toPx() * (a.value - b.value) / 0.2865f
        else 49.dp.toPx() * a.value * (1f - b.value) / 0.2047f
    }

    /** Radio de las esquinas sin escalar: círculo al principio y al final del cierre, [corner] en reposo. */
    fun radius(corner: Dp, lite: Boolean): Dp {
        if (lite) return corner
        val round = halfSide
        val rho0 = corner / round
        val rho = if (opening) {
            val e = elapsed
            if (e < 140f) 1f else 1f - (1f - rho0) * smooth((e - 140f) / 145f)
        } else 1f - (1f - rho0) * scale(0f, false).pow(2.2f)
        return round * rho
    }

    fun glassAlpha(lite: Boolean): Float {
        val r = raw.value
        if (lite) return r.coerceIn(0f, 1f)
        return if (opening) 1f else (r / 0.25f).coerceIn(0f, 1f)
    }

    fun contentAlpha(lite: Boolean): Float {
        if (lite) return 1f
        return if (opening) smooth((elapsed - 120f) / 100f) else raw.value.coerceIn(0f, 1f)
    }

    fun contentScale(lite: Boolean): Float = if (lite || !opening) 1f else 1.08f - 0.08f * smooth((elapsed - 120f) / 100f)

    /** Desenfoque del contenido en dp. */
    fun contentBlur(lite: Boolean): Float {
        if (lite) return 0f
        return if (opening) 8f * (1f - smooth((elapsed - 130f) / 100f))
        else minOf(8f, 28f * (1f - raw.value.coerceIn(0f, 1f)))
    }

    private fun smooth(x: Float): Float { val t = x.coerceIn(0f, 1f); return t * t * (3f - 2f * t) }
}
