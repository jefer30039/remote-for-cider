package cider.remote.app.ui.player

import cider.remote.app.R
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import cider.remote.app.ui.AppleIcons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import kotlin.math.roundToInt
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.disabled
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cider.remote.CiderRemote
import cider.remote.Link
import cider.remote.PlayerState
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cider.remote.app.app
import cider.remote.app.ui.Apple
import cider.remote.app.ui.components.ArtworkImage
import cider.remote.app.ui.components.TintedIcon
import androidx.compose.foundation.text.BasicText
import cider.remote.app.ui.components.glass
import cider.remote.app.ui.components.glassEdge
import cider.remote.app.ui.components.rememberSharedBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.shapes.Capsule
import kotlinx.coroutines.launch
import cider.remote.app.ui.components.GlassBackdrop
import cider.remote.app.ui.components.combinedClickableCompat

/** Cápsula flotante sobre la barra de pestañas; al tocarla abre la hoja. */
@Composable
fun MiniPlayer(
    remote: CiderRemote,
    state: PlayerState,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
    haze: GlassBackdrop? = null,
    /** 0 = normal, 1 = en línea con la barra minimizada (iOS 26: solo play, sin siguiente). Leído al medir. */
    compact: () -> Float = { 0f },
    /** Color de texto e iconos (blanco o negro según lo que hay detrás); leído al dibujar. */
    label: (() -> Color)? = null,
    /** Velo del vidrio (el mismo que el de la barra de pestañas), leído al dibujar. */
    container: (() -> Color)? = null,
    /** Para la miniatura de la carátula. */
    thumb: Modifier = Modifier,
    /** Solo el contenido, sin vidrio ni toques: el que va arriba de la tarjeta mientras la hoja crece o se encoge. */
    bare: Boolean = false,
    /** Mantener pulsado: la tarjeta y el menú de la canción (Apple Music en iOS 27). Ver [rememberMiniPress]. */
    menu: cider.remote.app.ui.components.MenuMorphAnchor? = null,
    onLongPress: (() -> Unit)? = null,
) {
    val shape = CircleShape
    val openDescription = stringResource(R.string.action_open_now_playing)
    val status = rememberMiniStatus(state, onOpen)
    val press = rememberMiniPress(state, status, bare, menu, onLongPress)
    androidx.compose.runtime.CompositionLocalProvider(LocalMiniInert provides bare) {
    // El mismo vidrio que la barra de pestañas (Kyant): vibrancia, desenfoque 8 dp, lente 24 dp,
    // brillo del canto y sombra propia, sobre la misma capa de la página.
    val backdrop = haze?.let { rememberSharedBackdrop(it) }
    val themeContainer = if (Apple.colors.isDark) Color(0xFF121212).copy(alpha = 0.4f) else Color(0xFFFAFAFA).copy(alpha = 0.4f)
    val veil: () -> Color = container ?: { themeContainer }
    val themeLabel = Apple.colors.label
    val themeSecondary = Apple.colors.secondaryLabel
    // Colores leídos al dibujar (ColorProducer y TintedIcon): la animación de tono no recompone.
    val primary: () -> Color = { label?.invoke() ?: themeLabel }
    val secondary: () -> Color = { label?.invoke()?.copy(alpha = 0.6f) ?: themeSecondary }
    Row(
        modifier.fillMaxWidth()
            .then(press.scale)
            .then(
                if (bare) Modifier
                else if (backdrop != null && !cider.remote.app.ui.Appearance.lite) Modifier.drawBackdrop(
                    backdrop = backdrop,
                    shape = { Capsule() },
                    effects = {
                        vibrancy()
                        blur(8f.dp.toPx())
                        lens(24f.dp.toPx(), 24f.dp.toPx())
                    },
                    onDrawSurface = { drawRect(veil()) },
                ) else Modifier.shadow(12.dp, shape, ambientColor = Color.Black.copy(alpha = 0.4f))
                    .clip(shape).background(Apple.colors.miniPlayer).border(0.5.dp, Apple.colors.circleBorder, shape),
            )
            .then(
                if (bare) Modifier.clearAndSetSemantics { }
                else Modifier.combinedClickableCompat(onClick = status.onTap, onLongClick = press.onLongClick, interactionSource = press.source)
                    .semantics { contentDescription = if (state.track != null) openDescription else listOfNotNull(status.title, status.subtitle).joinToString(". ") },
            )
            .padding(start = 12.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MiniArtwork(state, status, 32.dp, 120, thumb, secondary)
        Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
            BasicText(
                status.title, style = Apple.type.subhead.copy(fontSize = 14.sp, lineHeight = 17.sp, fontWeight = FontWeight.SemiBold),
                color = { primary() }, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            status.subtitle?.takeIf { it.isNotEmpty() }?.let {
                BasicText(
                    it, style = Apple.type.subhead.copy(fontSize = 14.sp, lineHeight = 17.sp),
                    color = { secondary() }, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
        }
        // Sin canción o sin conexión los botones se ven atenuados y no hacen nada (Apple Music).
        val buttons: () -> Color = if (status.active) primary else ({ primary().copy(alpha = 0.3f) })
        MiniButton(
            playIcon(state), stringResource(playLabel(state)), size = 22.dp, tint = buttons,
            enabled = status.active, onClick = remote::togglePlay,
        )
        // Radio en directo: no hay siguiente (atenuado, como sin canción).
        val live = state.isLiveNow
        val next: () -> Color = if (status.active && !live) primary else ({ primary().copy(alpha = 0.3f) })
        // Minimizado: el botón de siguiente se estrecha y desvanece.
        Box(
            Modifier.layout { measurable, constraints ->
                val placeable = measurable.measure(constraints)
                // El muelle rebota algo por encima de 1: acotar, o el ancho sale negativo.
                layout((placeable.width * (1f - compact().coerceIn(0f, 1f))).roundToInt(), placeable.height) { placeable.place(0, 0) }
            }.graphicsLayer { alpha = (1f - compact() * 2f).coerceIn(0f, 1f) },
        ) {
            MiniButton(AppleIcons.Forward, stringResource(R.string.action_next), tint = next, enabled = status.active && !live, onClick = remote::next)
        }
    }
    }
}

/**
 * La copia del miniplayer que va encima de la tarjeta mientras la hoja crece o se encoge: solo se ve. Sigue compuesta
 * (invisible) con la hoja abierta y, tras cerrarla, encima del miniplayer de verdad: si atendiera toques se los
 * quitaría (en la tablet, tras cerrar, tocar la canción ya no abría la hoja; visto el 2026-12-05).
 */
private val LocalMiniInert = androidx.compose.runtime.staticCompositionLocalOf { false }

@Composable
private fun MiniButton(
    icon: ImageVector,
    description: String,
    tint: Color = Apple.colors.label,
    size: androidx.compose.ui.unit.Dp = 28.dp,
    onClick: () -> Unit,
) {
    MiniButton(icon, description, tint = { tint }, size = size, enabled = true, onClick = onClick)
}

@Composable
private fun MiniButton(
    icon: ImageVector,
    description: String,
    tint: () -> Color,
    size: androidx.compose.ui.unit.Dp = 28.dp,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    // En la copia que va encima de la tarjeta de la hoja (ver SheetState) los botones no atienden toques.
    val inert = LocalMiniInert.current
    Box(
        Modifier.size(48.dp).clip(CircleShape).combinedClickableCompat(onClick = if (enabled && !inert) onClick else null)
            .semantics { contentDescription = description; role = Role.Button; if (!enabled) disabled() },
        contentAlignment = Alignment.Center,
    ) {
        TintedIcon(icon, size, tint)
    }
}

/**
 * Miniplayer de tablet (Apple Music en Xiaomi Pad): cápsula ancha de 63 dp con
 * aleatorio · anterior · play · siguiente · repetir, la canción y, al final,
 * letra y cola (que abren la hoja en ese modo); tocar la canción la abre como se dejó (`null`).
 */
@Composable
fun WideMiniPlayer(
    remote: CiderRemote,
    state: PlayerState,
    haze: GlassBackdrop,
    onOpen: (SheetMode?) -> Unit,
    modifier: Modifier = Modifier,
    /** Color de texto e iconos según lo que hay detrás (blanco o negro); leído al dibujar. */
    label: (() -> Color)? = null,
    /** Velo del vidrio, leído al dibujar. */
    container: (() -> Color)? = null,
    /** Para la miniatura de la carátula. */
    thumb: Modifier = Modifier,
    /** Solo el contenido, sin vidrio ni toques (ver MiniPlayer). */
    bare: Boolean = false,
    /** Mantener pulsada la canción: la tarjeta y el menú (ver MiniPlayer). */
    menu: cider.remote.app.ui.components.MenuMorphAnchor? = null,
    onLongPress: (() -> Unit)? = null,
) {
    val openDescription = stringResource(R.string.action_open_now_playing)
    val status = rememberMiniStatus(state) { onOpen(null) }
    val press = rememberMiniPress(state, status, bare, menu, onLongPress)
    androidx.compose.runtime.CompositionLocalProvider(LocalMiniInert provides bare) {
    // El mismo vidrio que el miniplayer y la barra del teléfono (Kyant): vibrancia, desenfoque
    // 8 dp, lente 24 dp, brillo del canto y sombra propia, sobre la misma capa de la página.
    val backdrop = rememberSharedBackdrop(haze)
    val themeContainer = if (Apple.colors.isDark) Color(0xFF121212).copy(alpha = 0.4f) else Color(0xFFFAFAFA).copy(alpha = 0.4f)
    val veil: () -> Color = container ?: { themeContainer }
    val themeLabel = Apple.colors.label
    val accent = Apple.colors.accent
    // Colores leídos al dibujar: la animación de tono no recompone el reproductor.
    val primary: () -> Color = { label?.invoke() ?: themeLabel }
    val secondary: () -> Color = { primary().copy(alpha = 0.6f) }
    val dim: () -> Color = { primary().copy(alpha = 0.45f) }
    val off: () -> Color = { primary().copy(alpha = 0.3f) }
    val on = status.active
    val main: () -> Color = if (on) primary else off
    Row(
        modifier.height(63.dp)
            .then(press.scale)
            .then(
                // Modo rendimiento: superficie lisa del tema, como el miniplayer sin vidrio.
                if (bare) Modifier.clearAndSetSemantics { }
                else if (cider.remote.app.ui.Appearance.lite) Modifier.shadow(12.dp, Capsule(), ambientColor = Color.Black.copy(alpha = 0.4f))
                    .clip(Capsule()).background(Apple.colors.miniPlayer).border(0.5.dp, Apple.colors.circleBorder, Capsule())
                else Modifier.drawBackdrop(
                    backdrop = backdrop,
                    shape = { Capsule() },
                    effects = {
                        vibrancy()
                        blur(8f.dp.toPx())
                        lens(24f.dp.toPx(), 24f.dp.toPx())
                    },
                    onDrawSurface = { drawRect(veil()) },
                ),
            )
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Radio en directo: solo detener; lo demás atenuado y sin efecto.
        val skip = on && !state.isLiveNow
        val shuffle = state.shuffle
        MiniButton(Icons.Filled.Shuffle, stringResource(R.string.action_shuffle), tint = { if (!skip) off() else if (shuffle) accent else dim() }, size = 22.dp, enabled = skip) { remote.toggleShuffle() }
        MiniButton(AppleIcons.Backward, stringResource(R.string.action_previous), tint = if (skip) main else ({ off() }), size = 30.dp, enabled = skip, onClick = remote::previous)
        MiniButton(
            playIcon(state), stringResource(playLabel(state)), tint = main, size = 26.dp, enabled = on, onClick = remote::togglePlay,
        )
        MiniButton(AppleIcons.Forward, stringResource(R.string.action_next), tint = if (skip) main else ({ off() }), size = 30.dp, enabled = skip, onClick = remote::next)
        val repeat = state.repeat
        MiniButton(
            if (repeat == cider.remote.model.RepeatMode.One) Icons.Filled.RepeatOne else Icons.Filled.Repeat, stringResource(R.string.action_repeat),
            tint = { if (!skip) off() else if (repeat != cider.remote.model.RepeatMode.None) accent else dim() }, size = 22.dp, enabled = skip,
        ) { remote.cycleRepeat() }
        Row(
            Modifier.weight(1f).padding(horizontal = 10.dp).clip(RoundedCornerShape(8.dp))
                .then(if (bare) Modifier else Modifier.combinedClickableCompat(onClick = status.onTap, onLongClick = press.onLongClick, interactionSource = press.source))
                .semantics { contentDescription = if (state.track != null) openDescription else listOfNotNull(status.title, status.subtitle).joinToString(". ") },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            MiniArtwork(state, status, 40.dp, 160, thumb, secondary)
            Column(Modifier.padding(start = 12.dp)) {
                BasicText(status.title, style = Apple.type.headline, color = { primary() }, maxLines = 1, overflow = TextOverflow.Ellipsis)
                status.subtitle?.takeIf { it.isNotEmpty() }?.let {
                    BasicText(it, style = Apple.type.subhead, color = { secondary() }, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        val hasTrack = state.track != null
        MiniButton(AppleIcons.Lyrics, stringResource(R.string.action_lyrics), tint = if (hasTrack) primary else off, size = 26.dp, enabled = hasTrack) { onOpen(SheetMode.Lyrics) }
        MiniButton(Icons.AutoMirrored.Filled.FormatListBulleted, stringResource(R.string.up_next), tint = if (hasTrack) primary else off, size = 26.dp, enabled = hasTrack) { onOpen(SheetMode.Queue) }
    }
    }
}

/**
 * Mantener pulsado el miniplayer (Apple Music en iOS 27): mientras se pulsa, la pieza entera se hincha un poco y, al
 * cumplirse la pulsación larga, sale de ella la tarjeta de la canción con su menú ([menu] es el ancla del menú, que
 * lee de aquí lo hinchada que está). Solo con canción, conexión y sin radio en directo; si el dedo se mueve (deslizar
 * hacia arriba abre la hoja) la pulsación se cancela y vuelve a su tamaño.
 */
private class MiniPress(val source: androidx.compose.foundation.interaction.MutableInteractionSource?, val onLongClick: (() -> Unit)?, val scale: Modifier)

/** Cuánto se hincha la pieza bajo el dedo antes de convertirse en la tarjeta. */
private const val MiniPressScale = 1.04f

@Composable
private fun rememberMiniPress(
    state: PlayerState, status: MiniStatus, bare: Boolean,
    menu: cider.remote.app.ui.components.MenuMorphAnchor?, onLongPress: (() -> Unit)?,
): MiniPress {
    val enabled = !bare && menu != null && onLongPress != null && state.track != null && status.active && !state.isLiveNow
    val source = androidx.compose.runtime.remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val inflate = androidx.compose.runtime.remember { androidx.compose.animation.core.Animatable(1f) }
    androidx.compose.runtime.LaunchedEffect(source, enabled) {
        if (!enabled) { inflate.snapTo(1f); return@LaunchedEffect }
        source.interactions.collect { i ->
            when (i) {
                is androidx.compose.foundation.interaction.PressInteraction.Press -> launch {
                    inflate.animateTo(MiniPressScale, androidx.compose.animation.core.tween(380, easing = androidx.compose.animation.core.FastOutSlowInEasing))
                }
                is androidx.compose.foundation.interaction.PressInteraction.Release,
                is androidx.compose.foundation.interaction.PressInteraction.Cancel -> launch {
                    inflate.animateTo(1f, androidx.compose.animation.core.spring(0.7f, 500f))
                }
            }
        }
    }
    if (menu != null && !bare) menu.pressScale = { inflate.value }
    val scale = androidx.compose.runtime.remember(inflate) { Modifier.graphicsLayer { scaleX = inflate.value; scaleY = inflate.value } }
    return MiniPress(if (enabled) source else null, if (enabled) onLongPress else null, scale)
}

/**
 * Lo que dice el miniplayer cuando no hay canción o no hay conexión (siempre está, como en Apple Music:
 * "Nada sonando" con la carátula gris y los botones atenuados). Sin conexión: tocarlo busca el PC.
 */
private class MiniStatus(
    val title: String, val subtitle: String?, val icon: ImageVector?, val active: Boolean, val onTap: () -> Unit,
    /** Conectando o buscando el PC: en el sitio de la carátula, la rueda de rayitas de la Biblioteca (pedido del usuario). */
    val loading: Boolean = false,
)

@Composable
private fun rememberMiniStatus(state: PlayerState, onOpen: () -> Unit): MiniStatus {
    val session = LocalContext.current.app.session
    val searching by session.searchingShown.collectAsStateWithLifecycle()
    val track = state.track
    // Al volver a la app el socket tarda un momento en reconectar y el enlace pasa por "sin conexión":
    // solo se enseña si dura más de 3 s (antes parpadeaba "No se puede conectar con Cider" cada vez).
    val linkOffline = state.link is Link.Offline
    // "Conectando…" que no acaba (la dirección guardada no existe en esta red, p. ej. fuera de casa): a los 8 s
    // cuenta como sin conexión, para que se pueda tocar y ver qué falla.
    // Cuenta el tiempo sin conexión de seguido: al reintentar, el enlace alterna entre "conectando" y "sin conexión"
    // y con esos dos como clave el contador volvía a empezar en cada intento.
    val linkDown = linkOffline || state.link == Link.Connecting
    val offlineNow by androidx.compose.runtime.rememberUpdatedState(linkOffline)
    val offline by androidx.compose.runtime.produceState(false, linkDown) {
        if (!linkDown) { value = false; return@produceState }
        kotlinx.coroutines.delay(3000)
        if (!offlineNow) kotlinx.coroutines.delay(5000)
        value = true
    }
    val offlineTitle = stringResource(R.string.status_offline)
    val offlineSubtitle = stringResource(if (searching) R.string.status_searching_network else R.string.status_tap_to_diagnose)
    // Sin conexión, tocarlo abre el diagnóstico (que además busca el PC en la red).
    val diagnose = { session.searchNow(); cider.remote.app.ui.components.ConnectionDoctor.open = true }
    return when {
        track != null -> MiniStatus(
            track.name,
            when {
                offline -> stringResource(if (searching) R.string.status_searching_network else R.string.status_offline)
                state.link == Link.Connecting -> stringResource(R.string.status_connecting)
                else -> track.artistName
            },
            null, active = !offline, onTap = if (offline) diagnose else onOpen,
            loading = if (offline) searching else state.link == Link.Connecting,
        )
        offline -> MiniStatus(offlineTitle, offlineSubtitle, Icons.Filled.WifiOff, active = false, onTap = diagnose, loading = searching)
        state.link == Link.Connecting || linkOffline -> MiniStatus(stringResource(R.string.status_connecting), null, Icons.Filled.MusicNote, active = false, onTap = {}, loading = true)
        // Emisora puesta que Cider aún no nombra (15–35 s): suena, pero no hay canción que abrir. Solo detener.
        state.liveGap -> MiniStatus(stringResource(R.string.status_live_radio), null, AppleIcons.TabRadio, active = true, onTap = {})
        else -> MiniStatus(stringResource(R.string.status_not_playing), null, Icons.Filled.MusicNote, active = false, onTap = {})
    }
}

/** Carátula, o un cuadro gris con un icono cuando no hay canción. */
@Composable
private fun MiniArtwork(state: PlayerState, status: MiniStatus, size: androidx.compose.ui.unit.Dp, px: Int, thumb: Modifier, tint: () -> Color) {
    val icon = status.icon
    if (status.loading) Box(
        thumb.size(size).clip(RoundedCornerShape(5.dp)).background(Apple.colors.fill),
        contentAlignment = Alignment.Center,
    ) { cider.remote.app.ui.components.ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(size * 0.6f)) }
    else if (state.track != null || icon == null) ArtworkImage(state.track?.artwork, size, thumb, shape = RoundedCornerShape(5.dp), px = px)
    else Box(
        thumb.size(size).clip(RoundedCornerShape(5.dp)).background(Apple.colors.fill),
        contentAlignment = Alignment.Center,
    ) { TintedIcon(icon, size * 0.55f, tint) }
}

/**
 * Fondo de la tarjeta mientras la hoja crece desde el miniplayer o se encoge hacia él (ver SheetState): hace de
 * vidrio del miniplayer con la forma de la tarjeta en cada fotograma; encima va la hoja, cuyo fondo lo tapa entre
 * p 0,6 y 0,9. En modo rendimiento (y antes de Android 12, sin `RenderEffect`), la superficie lisa del miniplayer.
 *
 * No es el vidrio de Kyant del miniplayer redimensionado: así se hizo primero y, con la tarjeta grande, cada
 * fotograma costaba 20–46 ms de hilo de render (la apertura iba a ~30 fps y el usuario la descartó por brusca).
 */
@Composable
fun SheetCardGlass(sheet: SheetState, haze: GlassBackdrop, dark: Boolean) {
    val veil = if (dark) Color(0xFF121212).copy(alpha = 0.4f) else Color(0xFFFAFAFA).copy(alpha = 0.4f)
    if (!cider.remote.app.ui.Appearance.lite && android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
        SheetCardLightGlass(sheet, haze, veil)
        return
    }
    val flat = Apple.colors.miniPlayer
    Box(
        Modifier.fillMaxSize()
            .graphicsLayer {
                val shown = sheet.visible && !sheet.settledOpen && sheet.backgroundAlpha < 1f
                alpha = if (shown) 1f else 0f
                clip = true
                shape = CardGlassShape(sheet.card(), sheet.radius())
                shadowElevation = if (shown) 6.dp.toPx() * (1f - sheet.backgroundAlpha) else 0f
                ambientShadowColor = Color.Black.copy(alpha = 0.3f)
                spotShadowColor = Color.Black.copy(alpha = 0.3f)
            }
            .drawBehind { drawRect(flat) },
    )
}

/**
 * Vidrio de la tarjeta sin cambiar de tamaño: una copia de la página a 1/4, desenfocada y con más color (como el
 * vidrio del miniplayer), a tamaño de pantalla, y lo que cambia en cada fotograma es el contorno que la recorta
 * (una propiedad de la capa). El de Kyant redimensionado en cada fotograma reservaba texturas nuevas cada vez.
 * Sigue en vivo: la copia se rehace cuando cambia la página.
 */
@Composable
private fun SheetCardLightGlass(sheet: SheetState, haze: GlassBackdrop, veil: Color) {
    val copy = androidx.compose.ui.graphics.rememberGraphicsLayer()
    val density = androidx.compose.ui.platform.LocalDensity.current
    val effect = androidx.compose.runtime.remember(density) {
        val r = with(density) { 8.dp.toPx() } / CardGlassScale
        val blur = android.graphics.RenderEffect.createBlurEffect(r, r, android.graphics.Shader.TileMode.CLAMP)
        val sat = android.graphics.ColorMatrix().apply { setSaturation(1.5f) }
        android.graphics.RenderEffect.createColorFilterEffect(android.graphics.ColorMatrixColorFilter(sat), blur).asComposeRenderEffect()
    }
    Box(
        Modifier.fillMaxSize()
            .graphicsLayer {
                val shown = sheet.visible && !sheet.settledOpen && sheet.backgroundAlpha < 1f
                alpha = if (shown) 1f else 0f
                clip = true
                shape = CardGlassShape(sheet.card(), sheet.radius())
                // Sombra de pieza de vidrio (la del miniplayer), que se va al pasar la tarjeta a ser la hoja.
                shadowElevation = if (shown) 6.dp.toPx() * (1f - sheet.backgroundAlpha) else 0f
                ambientShadowColor = Color.Black.copy(alpha = 0.25f)
                spotShadowColor = Color.Black.copy(alpha = 0.25f)
            }
            .drawBehind {
                val small = androidx.compose.ui.unit.IntSize(
                    kotlin.math.ceil(size.width / CardGlassScale).toInt(), kotlin.math.ceil(size.height / CardGlassScale).toInt(),
                )
                copy.renderEffect = effect
                copy.record(small) {
                    scale(1f / CardGlassScale, 1f / CardGlassScale, androidx.compose.ui.geometry.Offset.Zero) {
                        drawLayer(haze.layer)
                    }
                }
                scale(CardGlassScale, CardGlassScale, androidx.compose.ui.geometry.Offset.Zero) { drawLayer(copy) }
                drawRect(veil)
            },
    )
    // La línea de luz del borde del vidrio (el brillo de Kyant en el miniplayer: claro arriba a la izquierda y abajo a
    // la derecha, apagado en las otras dos esquinas), siguiendo a la tarjeta. Sin ella el vidrio se quedaba sin
    // borde durante toda la animación y se notaba sobre todo en el rebote del cierre (lo vio el usuario).
    Box(
        Modifier.fillMaxSize()
            .graphicsLayer {
                alpha = if (sheet.visible && !sheet.settledOpen) 1f - sheet.backgroundAlpha else 0f
                compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.ModulateAlpha
            }
            .drawBehind {
                val c = sheet.card()
                val w = 1.dp.toPx()
                if (c.width <= w * 2 || c.height <= w * 2) return@drawBehind
                val r = (sheet.radius() - w / 2f).coerceAtLeast(0f)
                // A lo largo de la diagonal de abajo-izquierda a arriba-derecha: apagado en esas dos esquinas.
                val dim = (sheet.radius() / kotlin.math.hypot(c.width, c.height)).coerceIn(0.02f, 0.3f)
                drawRoundRect(
                    brush = androidx.compose.ui.graphics.Brush.linearGradient(
                        0f to Color.White.copy(alpha = 0.10f), dim * 1.6f to Color.White.copy(alpha = 0.55f),
                        1f - dim * 1.6f to Color.White.copy(alpha = 0.55f), 1f to Color.White.copy(alpha = 0.10f),
                        start = androidx.compose.ui.geometry.Offset(c.left, c.bottom), end = androidx.compose.ui.geometry.Offset(c.right, c.top),
                    ),
                    topLeft = androidx.compose.ui.geometry.Offset(c.left + w / 2f, c.top + w / 2f),
                    size = androidx.compose.ui.geometry.Size(c.width - w, c.height - w),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(r),
                    style = androidx.compose.ui.graphics.drawscope.Stroke(w),
                )
            },
    )
}

private const val CardGlassScale = 4f

private class CardGlassShape(private val rect: androidx.compose.ui.geometry.Rect, private val radius: Float) : androidx.compose.ui.graphics.Shape {
    override fun createOutline(size: androidx.compose.ui.geometry.Size, layoutDirection: androidx.compose.ui.unit.LayoutDirection, density: androidx.compose.ui.unit.Density) =
        androidx.compose.ui.graphics.Outline.Rounded(androidx.compose.ui.geometry.RoundRect(rect, androidx.compose.ui.geometry.CornerRadius(radius)))
}

