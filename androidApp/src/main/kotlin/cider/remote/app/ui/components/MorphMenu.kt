package cider.remote.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.safeDrawing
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
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.layout.Layout
import com.kyant.backdrop.shadow.Shadow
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

/**
 * Botón del que sale un menú de vidrio (por ahora el ⋮ de la cabecera). Quien lo aloja escribe dónde está el
 * botón en pantalla y da una copia suya ([replica]) para que el menú la dibuje en su ventana.
 */
@Stable
class MenuMorphAnchor {
    /** Rectángulo del botón (o de la cápsula) en píxeles de pantalla. */
    var bounds by mutableStateOf(Rect.Zero)
    /** Verdadero mientras el menú está a la vista. */
    var active by mutableStateOf(false)
    /**
     * Copia de los iconos del botón (sin vidrio: el del menú hace de botón) que el menú dibuja **en su propia
     * ventana**, encima del vidrio que crece, mientras está a la vista (y mientras tanto [replaced] es verdadero y el botón de verdad no se dibuja). Así el relevo entre
     * el botón y el menú no se ve, y solo se anima una ventana: con el botón animándose en la principal y el
     * panel en la del menú, las dos se redibujaban en cada fotograma por el mismo hilo de render (al abrir se
     * perdía el 34 % de los fotogramas del menú en vez del 13 %).
     */
    var replica: (@Composable () -> Unit)? = null
    var replaced by mutableStateOf(false)
        internal set
    /**
     * Si el vidrio del botón es ahora el oscuro (iconos blancos; sobre un álbum lo es aunque el tema sea claro).
     * El vidrio del menú empieza con ese tono y pasa al del tema mientras crece; si no, en el relevo cambiaba de
     * tono de golpe.
     */
    var dark: (() -> Boolean)? = null
    /**
     * La tarjeta de la canción ([MorphMenu] con `header`) sale de este ancla, que es una pieza de vidrio entera (el
     * miniplayer, Apple Music en iOS 27): el vidrio del ancla crece hasta ser la tarjeta y el menú sale de ella. Con
     * [replica] = el contenido del ancla sin vidrio, que se funde al empezar. Mientras el menú está a la vista,
     * [replaced] es verdadero y el ancla de verdad no se dibuja (si no, quedaba debajo una cápsula vacía).
     */
    var card = false
    /** Lo hinchada que está el ancla al abrirse el menú (la pulsación la agranda un poco, como iOS). */
    var pressScale: () -> Float = { 1f }
}

/**
 * Cuántos menús de vidrio hay a la vista (abriéndose, abiertos o cerrándose). Mientras haya alguno, las ondas de
 * pulsación de la ventana principal se callan (ver `QuietRipple`): nada debe animarse por fotograma en la ventana
 * principal mientras el menú se mueve en la suya.
 */
internal object GlassMenus {
    var open by mutableIntStateOf(0)
}

/** Si está, [GlassMenu] crece desde ese botón en vez de ser un `DropdownMenu`. */
val LocalMenuMorph = staticCompositionLocalOf<MenuMorphAnchor?> { null }

/**
 * Menú de vidrio que sale de su botón. **Una sola forma** (pedido por el usuario el 2026-11-28: «el botón
 * debería simplemente cambiar de forma sin dejarse de ver en ningún momento»): el vidrio empieza siendo
 * exactamente el botón (círculo, o la cápsula ⋮ + Compartir), con su sombra, y crece con el borde superior
 * derecho quieto hasta el panel; al cerrar vuelve a ser el botón. Encima va la copia del botón, que se funde
 * en el primer tramo, y el contenido, a su tamaño y recortado por la forma, aparece después.
 *
 * Se descartó lo medido en iOS 27 (docs/menus-vidrio-ios.md §12), donde son dos gotas: el botón encogía a un
 * punto de 11 dp y el panel nacía de otro de 18 dp, casi invisible sobre fondo claro, y al cerrar se desvanecía
 * antes de llegar al botón; el usuario lo veía como que el vidrio desaparecía. De aquella medida se conservan
 * los muelles (`spring(0.75, 321)` al abrir, `spring(0.8, 165)` al cerrar), la caída (~36 dp al abrir, ~50 al
 * cerrar), cuándo se redondea la forma y los tiempos del contenido.
 *
 * El vidrio cambia de tamaño de verdad (no por escala de su capa): con escala distinta en cada eje las esquinas
 * salían elípticas y la forma del principio no era el círculo del botón.
 */
@Composable
internal fun MorphMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    anchor: MenuMorphAnchor,
    width: Dp,
    header: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val lite = cider.remote.app.ui.Appearance.lite
    val density = LocalDensity.current
    val morph = remember { MorphState() }
    var shown by remember { mutableStateOf(false) }
    // La ventana del Popup tarda unos fotogramas en aparecer: la animación espera a que dibuje el primero, con
    // el vidrio todavía en forma de botón encima del botón de verdad.
    var drawn by remember { mutableStateOf(false) }
    val counted = remember { booleanArrayOf(false) }
    LaunchedEffect(expanded) {
        if (expanded) {
            if (!counted[0]) { counted[0] = true; GlassMenus.open++ }
            shown = true
            if (!drawn) androidx.compose.runtime.snapshotFlow { drawn }.first { it }
            // Con tarjeta: no se anima hasta saber su alto (si no, el panel se coloca sin ella y salta).
            if (header != null) androidx.compose.runtime.snapshotFlow { morph.head }.first { it > 0 }
            anchor.active = true
            if (anchor.card && header != null) morph.startScale = anchor.pressScale()
            if (anchor.card || (!lite && anchor.replica != null)) anchor.replaced = true
            morph.run(open = true, lite = lite)
        } else if (shown) {
            // Al cerrar, el ancla vuelve sin hinchar: la tarjeta aterriza a su tamaño.
            morph.startScale = 1f
            morph.run(open = false, lite = lite)
            // Primero vuelve el botón de verdad y, cuando ya se ha dibujado, se va la ventana con su copia.
            if (anchor.replaced) { anchor.replaced = false; repeat(2) { withFrameNanos { } } }
            shown = false
            drawn = false
            anchor.active = false
            if (counted[0]) { counted[0] = false; GlassMenus.open-- }
        }
    }
    DisposableEffect(Unit) {
        onDispose {
            anchor.active = false; anchor.replaced = false
            if (counted[0]) { counted[0] = false; GlassMenus.open-- }
        }
    }
    if (!shown) return
    val card = header != null && anchor.card
    morph.row = if (header != null) anchor.bounds else null
    morph.card = card
    // En tablet las filas ocupan todo el ancho: la tarjeta sale donde estaba el dedo, no en el centro (pedido del usuario).
    val wide = cider.remote.app.ui.LocalWindowLayout.current.expanded
    morph.touchX = if (header != null && wide) LastTouch.x.takeUnless { it.isNaN() } else null

    val glass = LocalGlassBackdrop.current
    // Mientras se ve, el vidrio del menú se rehace ~30 veces por segundo para seguir lo que se mueve detrás (vídeos a
    // 24–30 fps, el fondo de la hoja); el menú vive en otra ventana y si no se quedaba congelado (lo vio el usuario).
    val pulse = remember { androidx.compose.runtime.mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        while (true) { withFrameNanos { }; kotlinx.coroutines.delay(33); pulse.longValue++ }
    }
    val backdrop = glass?.takeUnless { lite }?.let { rememberSharedBackdrop(it, pulse) }
    val darkVeil = Color(0xFF121212).copy(alpha = 0.4f)
    val lightVeil = Color(0xFFFAFAFA).copy(alpha = 0.4f)
    val surface = if (Apple.colors.isDark) darkVeil else lightVeil
    val flat = Apple.colors.bar.copy(alpha = 1f)
    val screenH = LocalConfiguration.current.screenHeightDp.dp
    // Posición de la raíz del Popup en pantalla, para pasar las coordenadas del botón a las suyas.
    var root by remember { mutableStateOf(Offset.Zero) }
    // Zona en la que cabe el panel: la ventana menos las barras del sistema y un margen.
    val safe = androidx.compose.foundation.layout.WindowInsets.safeDrawing
    val insets = safe.getTop(density) to safe.getBottom(density)
    val edge = with(density) { 10.dp.roundToPx() }
    val cardTop = with(density) { 14.dp.roundToPx() }
    val cardBottom = with(density) { 22.dp.roundToPx() }

    Popup(
        popupPositionProvider = TopLeftOfWindow,
        onDismissRequest = onDismiss,
        properties = PopupProperties(focusable = true, clippingEnabled = false),
    ) {
        Box(
            Modifier.fillMaxSize().onGloballyPositioned {
                root = it.positionOnScreen()
                val x = root.x.roundToInt(); val y = root.y.roundToInt()
                // Con tarjeta (capturas de iOS): arriba, ~14 dp bajo la barra de estado; abajo, ~22 dp sobre la de gestos.
                val top = if (header != null) cardTop else edge
                val bottom = if (header != null) cardBottom else edge
                morph.screen = IntRect(x + edge, y + insets.first + top, x + it.size.width - edge, y + it.size.height - insets.second - bottom)
            }.drawWithContent { drawContent(); if (!drawn) drawn = true },
        ) {
            // Tocar fuera cierra (igual que elegir una fila). Los menús de botón no oscurecen nada (iOS); el de
            // mantener pulsado una canción ([header]) sí oscurece la página, como Apple Music.
            Box(
                Modifier.fillMaxSize()
                    .then(if (header != null) Modifier.drawBehind { drawRect(Color.Black.copy(alpha = 0.35f * morph.grown())) } else Modifier)
                    .pointerInput(Unit) { detectTapGestures { onDismiss() } },
            )
            // La tarjeta sale del vidrio del ancla (el miniplayer): crece desde su rectángulo, con su vidrio, y pasa
            // a ser la tarjeta opaca mientras el contenido del ancla se funde y el de la tarjeta aparece.
            if (header != null && card) {
                val cardBg = songCardColor(androidx.compose.foundation.isSystemInDarkTheme())
                val gapPx = with(density) { HeaderGap.roundToPx() }
                val maxW = with(density) { (LocalConfiguration.current.screenWidthDp - 40).dp.roundToPx() }
                val miniFlat = Apple.colors.miniPlayer
                val chrome = if (backdrop != null) Modifier.drawBackdrop(
                    backdrop = backdrop,
                    shape = { RoundedRectangle(with(density) { morph.cardRadius(anchor, density, lite).toDp() }) },
                    effects = {
                        vibrancy()
                        blur(8.dp.toPx())
                        lens(24.dp.toPx(), 24.dp.toPx())
                    },
                    onDrawSurface = {
                        val from = anchor.dark?.invoke()?.let { if (it) darkVeil else lightVeil } ?: surface
                        drawRect(androidx.compose.ui.graphics.lerp(from, cardBg, morph.cardSolid()))
                    },
                ) else Modifier.graphicsLayer {
                    alpha = if (lite) morph.grown() else 1f
                    shape = RoundedCornerShape(morph.cardRadius(anchor, density, lite))
                    clip = true
                    shadowElevation = 12.dp.toPx()
                }.drawBehind { drawRect(androidx.compose.ui.graphics.lerp(miniFlat, cardBg, morph.cardSolid())) }
                Layout(
                    content = {
                        Box { if (!lite) anchor.replica?.invoke() }
                        Box { androidx.compose.runtime.CompositionLocalProvider(LocalCardChrome provides false) { header() } }
                    },
                    modifier = Modifier
                        .offset { val c = morph.cardRect(anchor, this, lite); IntOffset(c.left - root.x.roundToInt(), c.top - root.y.roundToInt()) }
                        .graphicsLayer { val k = morph.cardScale(); scaleX = k; scaleY = k }
                        .then(chrome)
                        .graphicsLayer { clip = true; shape = RoundedCornerShape(morph.cardRadius(anchor, density, lite)) },
                ) { measurables, _ ->
                    val content = measurables[1].measure(Constraints(maxWidth = maxW))
                    val h = content.height + gapPx
                    if (morph.head != h) morph.head = h
                    if (morph.headW != content.width) morph.headW = content.width
                    val b = anchor.bounds
                    val face = measurables[0].measure(
                        Constraints.fixed(b.width.roundToInt().coerceAtLeast(1), b.height.roundToInt().coerceAtLeast(1)),
                    )
                    val c = morph.cardRect(anchor, this, lite)
                    layout(c.width, c.height) {
                        face.placeWithLayer(0, (c.height - face.height) / 2) { alpha = morph.faceAlpha(lite) }
                        content.placeWithLayer(0, 0) { alpha = morph.cardContentAlpha(lite) }
                    }
                }
            }
            // Tarjeta de la canción encima del panel abierto, alineada a su izquierda (Apple Music en iOS 27).
            if (header != null && !card) {
                val gapPx = with(density) { HeaderGap.roundToPx() }
                Box(
                    Modifier
                        .onSizeChanged { val h = it.height + gapPx; if (morph.head != h) morph.head = h; if (morph.headW != it.width) morph.headW = it.width }
                        // Siempre encima del panel tal como está en este fotograma: sale de la fila con él y vuelve a ella.
                        .offset {
                            val r = morph.rect(anchor, this, lite)
                            IntOffset(r.left - root.x.roundToInt(), r.top - morph.head - root.y.roundToInt())
                        }
                        .graphicsLayer {
                            if (lite) { alpha = morph.grown(); return@graphicsLayer }
                            val k = morph.g.value.coerceIn(0f, 1.2f)
                            alpha = (k / 0.25f).coerceIn(0f, 1f) * if (morph.head == 0) 0f else 1f
                            scaleX = 0.75f + 0.25f * k; scaleY = scaleX
                            transformOrigin = TransformOrigin(0f, 1f)
                        },
                ) { header() }
            }

            val corner = with(density) { GlassMenuCorner.toPx() }
            val layer: GraphicsLayerScope.() -> Unit = {
                if (lite) {
                    // Modo rendimiento: el panel entero, algo encogido, y un fundido.
                    val p = morph.g.value.coerceIn(0f, 1f)
                    scaleX = 0.95f + 0.05f * p; scaleY = scaleX
                    alpha = p
                } else alpha = morph.glassAlpha(anchor)
            }
            // Recorta el contenido (que va a su tamaño) con la forma del vidrio. En una capa interior: puesto en la
            // del vidrio recortaba también su sombra, y sin sombra el vidrio pequeño no se veía sobre fondo claro.
            val clipper = Modifier.graphicsLayer {
                clip = true
                shape = RoundedCornerShape(morph.radius(anchor, density, corner, lite))
            }
            val body = if (backdrop != null) Modifier.drawBackdrop(
                backdrop = backdrop,
                shape = { RoundedRectangle(with(density) { morph.radius(anchor, density, corner, lite).toDp() }) },
                effects = {
                    vibrancy()
                    blur(14.dp.toPx())
                    lens(24.dp.toPx(), 24.dp.toPx())
                },
                highlight = { Highlight.Default },
                // Con sombra todo el recorrido: sobre fondo claro el vidrio pequeño no se distinguía de la página y
                // parecía que el botón desaparecía. Pequeño, la del botón de cabecera (marcada y corta); abierto,
                // la de un panel (ancha y suave).
                shadow = {
                    val k = morph.grown()
                    Shadow(
                        radius = 7.dp + (26.dp - 7.dp) * k, offset = DpOffset(0.dp, 2.dp + (8.dp - 2.dp) * k),
                        color = Color.Black.copy(alpha = 0.27f + (0.20f - 0.27f) * k),
                    )
                },
                layerBlock = layer,
                onDrawSurface = {
                    val from = anchor.dark?.invoke()?.let { if (it) darkVeil else lightVeil } ?: surface
                    drawRect(androidx.compose.ui.graphics.lerp(from, surface, morph.toned()))
                },
            ) else Modifier.graphicsLayer {
                layer()
                shape = RoundedCornerShape(morph.radius(anchor, density, corner, lite))
                shadowElevation = 12.dp.toPx()
            }.background(flat, RoundedCornerShape(GlassMenuCorner))

            Layout(
                content = {
                    // 0: la copia del botón, que se funde mientras el vidrio crece (debajo del contenido: no le quita toques).
                    Box(Modifier.graphicsLayer { alpha = morph.buttonAlpha(lite) }) { if (!lite && !card) anchor.replica?.invoke() }
                    // 1: el contenido, siempre a su tamaño.
                    Column(
                        Modifier
                            // Con el vidrio aún pequeño las filas están debajo sin verse: que no atiendan toques.
                            .pointerInput(Unit) {
                                awaitPointerEventScope {
                                    while (true) {
                                        val e = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                                        if (!morph.interactive) e.changes.forEach { it.consume() }
                                    }
                                }
                            }
                            .graphicsLayer {
                                alpha = morph.contentAlpha(lite)
                                val lens = morph.contentLens(lite)
                                scaleX = lens; scaleY = lens
                                transformOrigin = TransformOrigin.Center
                                val px = if (lite || android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S) 0
                                else (morph.contentBlur(lite) * density.density).toInt() / 2 * 2
                                renderEffect = MenuBlur.of(px)
                                compositingStrategy = if (renderEffect == null) CompositingStrategy.ModulateAlpha else CompositingStrategy.Auto
                            }
                            .verticalScroll(rememberScrollState())
                            .padding(vertical = 10.dp),
                        content = content,
                    )
                },
                modifier = Modifier
                    .offset { val r = morph.rect(anchor, this, lite); IntOffset(r.left - root.x.roundToInt(), r.top - root.y.roundToInt()) }
                    .then(body).then(clipper),
            ) { measurables, _ ->
                val pw = width.roundToPx()
                val column = measurables[1].measure(Constraints(minWidth = pw, maxWidth = pw, maxHeight = (screenH * 0.75f).roundToPx()))
                val size = IntSize(column.width, column.height)
                if (morph.panel != size) morph.panel = size
                val button = measurables[0].measure(Constraints())
                val r = morph.rect(anchor, density, lite)
                layout(r.width, r.height) {
                    // La copia del botón y el contenido, centrados en la forma (con ella en forma de botón, la copia
                    // cae justo sobre el de verdad; en la esquina, al crecer redonda, el icono asomaba por el borde).
                    button.place((r.width - button.width) / 2, (r.height - button.height) / 2)
                    // Desde la tarjeta, el contenido se descubre desde arriba a la izquierda, como el panel.
                    if (card) column.place(0, 0) else column.place((r.width - column.width) / 2, (r.height - column.height) / 2)
                }
            }
        }
    }
}

/** Separación entre la tarjeta de la canción y el panel (21 pt en las capturas de iOS). */
private val HeaderGap = 21.dp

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
 * Estado de la animación. `g` es la forma (0 = el botón, 1 = el panel): abre a 1 con `spring(0.75, 321)` y
 * cierra a 0 con `spring(0.8, 165)` desde donde esté (una interrupción no salta). La caída es un pulso de dos
 * muelles; el reloj da los ms desde el inicio de la fase para la lente y los tiempos del contenido al cerrar.
 */
@Stable
private class MorphState {
    val g = Animatable(0f)
    private val a = Animatable(0f)
    private val b = Animatable(0f)
    var opening by mutableStateOf(true)
    /** Milisegundos desde el inicio de la fase. */
    var elapsed by mutableFloatStateOf(0f)
    /** Tamaño del panel abierto (px). */
    var panel by mutableStateOf(IntSize.Zero)
    /** Dónde cabe el panel, en píxeles de pantalla (la ventana sin barras del sistema ni margen). */
    var screen by mutableStateOf(IntRect.Zero)
    /** Alto de la tarjeta de encima del panel más su separación (px); 0 sin tarjeta. */
    var head by mutableIntStateOf(0)
    /**
     * Modo tarjeta (mantener pulsada una canción, Apple Music en iOS 27): la fila de la que sale, en píxeles de
     * pantalla. El bloque tarjeta + panel nace en la fila y acaba centrado a lo ancho, con la tarjeta a la altura
     * de la fila si cabe; sin caída. Nulo en los menús de botón.
     */
    var row by mutableStateOf<Rect?>(null)
    /** Ancho de la tarjeta (px): en modo tarjeta lo centrado es la tarjeta y el panel se alinea a su izquierda. */
    var headW by mutableIntStateOf(0)
    /** En tablet, la x (px de pantalla) del dedo que mantuvo pulsada la fila: la tarjeta se centra ahí y no en la pantalla. */
    var touchX by mutableStateOf<Float?>(null)
    /** La tarjeta sale del vidrio del ancla (ver [MenuMorphAnchor.card]). */
    var card by mutableStateOf(false)
    /** Escala del ancla al abrirse (hinchada por la pulsación); 1 al cerrar. */
    var startScale by mutableFloatStateOf(1f)

    /** Las filas atienden toques: solo con el menú abierto o casi. */
    val interactive: Boolean get() = opening && g.value > 0.6f

    suspend fun run(open: Boolean, lite: Boolean) = coroutineScope {
        // El reloj a 0 antes de cambiar de fase: con el de la apertura (en reposo, muy grande) el primer fotograma
        // del cierre dejaba el contenido a alfa 0 un instante.
        elapsed = 0f
        opening = open
        if (lite) {
            g.animateTo(if (open) 1f else 0f, tween(150))
            return@coroutineScope
        }
        a.snapTo(0f); b.snapTo(0f)
        val start = withFrameNanos { it }
        elapsed = 0f
        val clock = launch { while (true) withFrameNanos { elapsed = (it - start) / 1_000_000f } }
        val pulses = launch {
            if (open) {
                launch { a.animateTo(1f, spring(0.6f, 576f)) }
                b.animateTo(1f, spring(0.9f, 400f))
            } else {
                launch { a.animateTo(1f, spring(1f, 400f)) }
                b.animateTo(1f, spring(1f, 576f))
            }
        }
        g.animateTo(if (open) 1f else 0f, if (open) spring(0.75f, 321f) else spring(0.8f, 165f, visibilityThreshold = 0.002f))
        pulses.join()
        clock.cancel()
        elapsed = 1e4f
    }

    private fun smooth(x: Float): Float { val t = x.coerceIn(0f, 1f); return t * t * (3f - 2f * t) }
    private fun smooth(e0: Float, e1: Float, x: Float) = smooth((x - e0) / (e1 - e0))

    /** Caída en el sentido de apertura (px, hacia abajo): pulso de dos muelles que acaba en 0. */
    private fun drift(den: Density): Float = with(den) {
        if (row != null) return 0f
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

    /**
     * De dónde sale el vidrio: el botón (o la cápsula) si el ancla lo es. Un ancla sin tamaño (un punto en la
     * esquina de una fila) o grande (una tarjeta entera, en los menús de pulsación larga) no es un botón: ahí
     * nace de una gota pequeña en su centro.
     */
    private fun origin(anchor: MenuMorphAnchor, den: Density): Rect = with(den) {
        if (card) {
            // El panel sale de debajo de la tarjeta tal como está en este fotograma.
            val c = cardRect(anchor, den, false)
            val y = c.bottom + HeaderGap.toPx()
            return Rect(c.left.toFloat(), y, c.left + panel.width * 0.45f, y + panel.height * 0.2f)
        }
        row?.let { r ->
            // El panel nace pequeño justo debajo de donde empieza la tarjeta (sobre la fila, a 16 dp de su borde),
            // así la tarjeta, que va siempre pegada encima del panel, sale de la fila.
            val x = touchX?.let { (it - panel.width * 0.225f).coerceIn(r.left, maxOf(r.left, r.right - panel.width * 0.45f)) }
                ?: (r.left + 16.dp.toPx())
            val y = r.top + head
            return Rect(x, y, x + panel.width * 0.45f, y + panel.height * 0.2f)
        }
        val b = anchor.bounds
        val big = 72.dp.toPx()
        if (b.width >= 8f && b.height >= 8f && b.width <= big * 1.6f && b.height <= big) return b
        val r = 14.dp.toPx()
        Rect(b.center.x - r, b.center.y - r, b.center.x + r, b.center.y + r)
    }

    /**
     * Dónde queda el panel abierto. Hacia abajo desde el borde superior del botón o, si no cabe, subido lo justo
     * para caber; a lo ancho, centrado en el botón salvo que se salga de la
     * pantalla, y entonces alineado con el lado del botón que da a ese borde (el ⋮ de cabecera: bordes derechos).
     */
    private fun target(o: Rect): IntRect {
        val pw = panel.width; val ph = panel.height
        val s = screen
        row?.let { r ->
            // Capturas del usuario (2026-12-04): la tarjeta va centrada a lo ancho y el panel empieza en su borde izquierdo.
            val w = if (headW > 0) headW else pw
            val cx = touchX ?: if (s.width > 0) (s.left + s.right) / 2f else r.center.x
            var left = (cx - w / 2f).roundToInt()
            if (s.width > 0) left = left.coerceIn(s.left, maxOf(s.left, s.right - maxOf(pw, w)))
            val total = ph + head
            var top = r.top.roundToInt()
            if (s.height > 0) { if (top + total > s.bottom) top = s.bottom - total; top = maxOf(s.top, top) }
            top += head
            return IntRect(left, top, left + pw, top + ph)
        }
        var left = (o.center.x - pw / 2f).roundToInt()
        if (s.width > 0) {
            if (left + pw > s.right) left = o.right.roundToInt() - pw
            else if (left < s.left) left = o.left.roundToInt()
            left = left.coerceIn(s.left, maxOf(s.left, s.right - pw))
        }
        // Hacia abajo desde el borde superior del botón; si no cabe, sube lo justo (iOS: el menú del ⋯ de una fila
        // baja se queda encima de la barra con el botón dentro de él; antes se daba la vuelta y crecía hacia arriba
        // desde el borde inferior del botón).
        var top = o.top.roundToInt()
        if (s.height > 0 && top + ph > s.bottom) top = s.bottom - ph
        if (s.height > 0) top = maxOf(s.top, top)
        return IntRect(left, top, left + pw, top + ph)
    }

    /** Dónde queda el panel abierto (sin la caída), para colocar la tarjeta de encima. */
    fun panelTarget(anchor: MenuMorphAnchor, den: Density): IntRect = target(origin(anchor, den))

    /**
     * El vidrio en este fotograma, en píxeles de pantalla: del rectángulo del botón al del panel, en línea recta,
     * más la caída (hacia donde crece). Si el muelle del cierre pasa de largo, el botón se encoge un poco
     * alrededor de su centro y vuelve.
     */
    fun rect(anchor: MenuMorphAnchor, den: Density, lite: Boolean): IntRect {
        val o = origin(anchor, den)
        val pw = panel.width; val ph = panel.height
        val t = target(o)
        if (lite || pw == 0 || ph == 0) return t
        if (card) {
            // Pegado debajo de la tarjeta tal como está en este fotograma, y se despliega desde su esquina de arriba a
            // la izquierda (una gota redonda creciendo en el centro se veía como una burbuja que tapaba la tarjeta).
            val c = cardRect(anchor, den, false)
            val k = 0.55f + 0.45f * smooth(0.15f, 0.8f, g.value)
            val top = c.bottom + with(den) { HeaderGap.roundToPx() }
            return IntRect(c.left, top, c.left + (pw * k).roundToInt(), top + (ph * k).roundToInt())
        }
        val p = g.value
        val up = t.top < o.top.roundToInt()
        val fall = drift(den).roundToInt() * if (up) -1 else 1
        if (p < 0f) {
            val k = (1f + p * 4f).coerceAtLeast(0.8f)
            val w = (o.width * k).roundToInt().coerceAtLeast(1); val h = (o.height * k).roundToInt().coerceAtLeast(1)
            val left = (o.center.x - w / 2f).roundToInt(); val y = (o.center.y - h / 2f).roundToInt() + fall
            return IntRect(left, y, left + w, y + h)
        }
        fun mix(a: Float, b: Int) = (a + (b - a) * p).roundToInt()
        val left = mix(o.left, t.left); val right = maxOf(left + 1, mix(o.right, t.right))
        val top = mix(o.top, t.top); val bottom = maxOf(top + 1, mix(o.bottom, t.bottom))
        return IntRect(left, top + fall, right, bottom + fall)
    }

    /**
     * Opacidad del vidrio. Desde un botón de vidrio (con copia) es siempre 1: el botón no deja de verse. Desde un
     * botón sin vidrio (el ⋮ de una fila) o un punto, el vidrio se materializa en el primer tramo y se va al final.
     */
    fun glassAlpha(anchor: MenuMorphAnchor): Float =
        if (card) smooth(0.2f, 0.45f, g.value) else if (anchor.replica != null) 1f else smooth(0f, 0.1f, g.value)

    /**
     * La tarjeta que sale del ancla, en píxeles de pantalla: del rectángulo del ancla al de la tarjeta abierta (encima
     * del panel, alineada a su izquierda). Algo por delante del panel, que sale de ella.
     */
    fun cardRect(anchor: MenuMorphAnchor, den: Density, lite: Boolean): IntRect = with(den) {
        val t = target(Rect.Zero)
        val gap = HeaderGap.roundToPx()
        val to = IntRect(t.left, t.top - head, t.left + maxOf(headW, 1), t.top - gap)
        val b = anchor.bounds
        if (lite || head == 0) return if (head == 0) IntRect(b.left.roundToInt(), b.top.roundToInt(), b.right.roundToInt(), b.bottom.roundToInt()) else to
        val p = g.value.coerceAtLeast(0f)
        fun mix(a: Float, b: Int) = (a + (b - a) * p).roundToInt()
        val left = mix(b.left, to.left); val right = maxOf(left + 1, mix(b.right, to.right))
        val top = mix(b.top, to.top); val bottom = maxOf(top + 1, mix(b.bottom, to.bottom))
        IntRect(left, top, right, bottom)
    }

    /** Esquinas de la tarjeta: las de la cápsula del ancla al principio, las de la tarjeta al llegar. */
    fun cardRadius(anchor: MenuMorphAnchor, den: Density, lite: Boolean): Float = with(den) {
        val end = SongCardCorner.toPx()
        if (lite) return end
        val r = cardRect(anchor, den, false)
        val round = minOf(r.width, r.height) / 2f
        (round + (end - round) * smooth(0f, 0.6f, g.value)).coerceIn(0f, round)
    }

    /** Cuánto ha pasado la tarjeta del vidrio del ancla a su fondo opaco. */
    fun cardSolid(): Float = smooth(0.05f, 0.5f, g.value)

    /** El contenido del ancla (la copia del miniplayer): entero al principio, fundido enseguida. */
    fun faceAlpha(lite: Boolean): Float = if (lite) 0f else 1f - smooth(0.04f, 0.3f, g.value)

    /** El contenido de la tarjeta: aparece mientras crece. */
    fun cardContentAlpha(lite: Boolean): Float = if (lite) 1f else smooth(0.2f, 0.6f, g.value)

    /** La hinchazón de la pulsación, que se deshace mientras la tarjeta crece. */
    fun cardScale(): Float = 1f + (startScale - 1f) * (1f - smooth(0f, 0.35f, g.value.coerceAtLeast(0f)))

    /**
     * Radio de las esquinas (px): redondo del todo (el círculo o la cápsula del botón) hasta pasada la mitad de
     * la apertura y [corner] al llegar; al cerrar se redondea en el primer 45 % del recorrido.
     */
    fun radius(anchor: MenuMorphAnchor, den: Density, corner: Float, lite: Boolean): Float {
        if (lite) return corner
        val r = rect(anchor, den, false)
        if (card) return minOf(corner, minOf(r.width, r.height) / 2f)
        val round = minOf(r.width, r.height) / 2f
        val p = g.value
        val square = if (opening) smooth(0.55f, 1f, p) else 1f - smooth(0f, 0.45f, 1f - p)
        return (round + (corner - round) * square).coerceIn(0f, round)
    }

    /** Cuánto ha pasado el vidrio del tono del botón (0) al del menú (1). */
    fun toned(): Float = smooth(0.04f, 0.45f, g.value)

    /** Cuánto ha crecido el vidrio desde el botón (0) hasta el panel (1). */
    fun grown(): Float = g.value.coerceIn(0f, 1f)

    /** La copia del botón: entera con el vidrio en forma de botón, fundida mientras empieza a crecer. */
    fun buttonAlpha(lite: Boolean): Float = if (lite) 0f else 1f - smooth(0f, 0.22f, g.value)

    fun contentAlpha(lite: Boolean): Float {
        if (lite) return 1f
        return if (opening) smooth(0.15f, 0.6f, g.value) else 1f - smooth(0f, 100f, elapsed)
    }

    /** Lente del contenido al abrir: se amplía un 10 % y vuelve. */
    fun contentLens(lite: Boolean): Float =
        if (lite || !opening) 1f else 1f + 0.10f * (smooth(100f, 180f, elapsed) - smooth(180f, 300f, elapsed))

    /** Desenfoque del contenido en dp: borroso hasta llegar a su ancho y enfocado en ~40 ms. */
    fun contentBlur(lite: Boolean): Float {
        if (lite) return 0f
        return if (opening) 10f * (1f - smooth(0.93f, 1f, g.value))
        else 8f * smooth(0f, 50f, elapsed)
    }
}

/** Dónde empezó el último toque en la ventana principal (px de pantalla); lo anota `MainActivity.dispatchTouchEvent`. */
object LastTouch {
    var x: Float = Float.NaN
}
