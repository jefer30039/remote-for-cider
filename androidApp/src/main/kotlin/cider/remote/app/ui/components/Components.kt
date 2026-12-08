package cider.remote.app.ui.components

import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.res.stringResource
import cider.remote.app.R
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cider.remote.app.ui.Apple
import cider.remote.app.ui.LocalWindowLayout
import cider.remote.model.Artwork
import coil3.compose.AsyncImage

/** Carátula con fondo de relleno mientras carga. */
@Composable
fun ArtworkImage(
    artwork: Artwork?,
    size: Dp,
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(if (size >= 120.dp) 10.dp else 6.dp),
    px: Int = 300,
    /** Tamaño menor que suele estar ya en memoria: se ve debajo mientras llega el grande. */
    preview: Int? = null,
) {
    Box(modifier.size(size).clip(shape).background(Apple.colors.fill)) {
        // Sin carátula (playlist recién creada, vacía): una nota, como Apple Music.
        if (artwork == null) Icon(
            androidx.compose.material.icons.Icons.Filled.MusicNote, null, tint = Apple.colors.secondaryLabel,
            modifier = Modifier.align(Alignment.Center).size(size * 0.4f),
        )
        if (preview != null) AsyncImage(
            model = artwork?.sized(preview),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
        AsyncImage(
            model = artwork?.sized(px),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
    }
}

/**
 * Icono cuyo color se lee al dibujar ([tint]): cambiarlo no recompone ni crea capas
 * (un `graphicsLayer { colorFilter }` abre una capa fuera de pantalla por icono).
 */
@Composable
fun TintedIcon(icon: ImageVector, size: Dp, tint: () -> Color, modifier: Modifier = Modifier) {
    val painter = androidx.compose.ui.graphics.vector.rememberVectorPainter(icon)
    Box(modifier.size(size).drawBehind { with(painter) { draw(this@drawBehind.size, colorFilter = androidx.compose.ui.graphics.ColorFilter.tint(tint())) } })
}

/** Monograma para artistas sin foto (la biblioteca de Cider no la trae). */
@Composable
fun Monogram(name: String, size: Dp, modifier: Modifier = Modifier) {
    Box(
        modifier.size(size).clip(CircleShape).background(Apple.colors.fill),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            name.trim().firstOrNull()?.uppercase() ?: "?",
            style = if (size > 80.dp) Apple.type.largeTitle else Apple.type.title3,
            color = Apple.colors.secondaryLabel,
        )
    }
}

/** Título grande de iOS con botones a la derecha. */
@Composable
fun LargeTitle(title: String, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    Row(
        modifier.fillMaxWidth().padding(start = LocalWindowLayout.current.margin, end = LocalWindowLayout.current.margin, top = 16.dp, bottom = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = Apple.type.largeTitle, color = Apple.colors.label, modifier = Modifier.weight(1f))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), content = actions)
    }
}

/** Botón circular de 44 dp con icono monocromo (como los de la cabecera de Apple Music). */
@Composable
fun CircleButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    background: Color = Apple.colors.circle,
    tint: Color = Apple.colors.label,
    size: Dp = 40.dp,
    border: Color? = Apple.colors.circleBorder,
    iconSize: Dp = size * 0.55f,
    /** Capa del icono (a todo el círculo, para que un desenfoque no salga cortado en recto). */
    iconLayer: Modifier? = null,
    /** Color del icono leído al dibujar (sustituye a [tint]): un color animado no recompone a quien llama. */
    tintAt: (() -> Color)? = null,
) {
    Box(
        modifier.size(size).clip(CircleShape).background(background)
            .then(if (border != null) Modifier.border(0.5.dp, border, CircleShape) else Modifier)
            .combinedClickableCompat(onClick = onClick)
            .semantics { this.contentDescription = contentDescription; role = Role.Button },
        contentAlignment = Alignment.Center,
    ) {
        val glyph: @Composable () -> Unit = {
            if (tintAt != null) TintedIcon(icon, iconSize, tintAt) else Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(iconSize))
        }
        if (iconLayer == null) glyph()
        else Box(Modifier.matchParentSize().then(iconLayer), contentAlignment = Alignment.Center) { glyph() }
    }
}

/** Fila de lista: elemento inicial, textos y separador alineado con el texto. */
@Composable
fun ListRow(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    titleColor: Color = Apple.colors.label,
    subtitleColor: Color = Apple.colors.secondaryLabel,
    leading: (@Composable () -> Unit)? = null,
    leadingWidth: Dp = 0.dp,
    trailing: (@Composable () -> Unit)? = null,
    showDivider: Boolean = true,
    minHeight: Dp = 44.dp,
    titleStyle: androidx.compose.ui.text.TextStyle? = null,
    dividerColor: Color = Apple.colors.separator,
    onClick: (() -> Unit)? = null,
    onLongClick: (() -> Unit)? = null,
) {
    Box(
        modifier.fillMaxWidth()
            .combinedClickableCompat(onClick = onClick, onLongClick = onLongClick),
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = minHeight).padding(start = LocalWindowLayout.current.margin, end = LocalWindowLayout.current.margin - 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (leading != null) {
                Box(Modifier.width(leadingWidth), contentAlignment = Alignment.CenterStart) { leading() }
            }
            Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                Text(title, style = titleStyle ?: Apple.type.body, color = titleColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!subtitle.isNullOrBlank()) Text(
                    subtitle, style = Apple.type.subhead, color = subtitleColor,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
            if (trailing != null) trailing()
        }
        if (showDivider) {
            Box(
                Modifier.align(Alignment.BottomStart).padding(start = LocalWindowLayout.current.margin + leadingWidth, end = LocalWindowLayout.current.margin)
                    .fillMaxWidth().height(0.5.dp).background(dividerColor),
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
fun Modifier.combinedClickableCompat(
    onClick: (() -> Unit)?, onLongClick: (() -> Unit)? = null, ripple: Boolean = true,
    interactionSource: androidx.compose.foundation.interaction.MutableInteractionSource? = null,
): Modifier =
    if (onClick == null && onLongClick == null) this
    // Sin onda ([ripple] = false): la onda del sistema se anima en el hilo de render y ensucia la página
    // en cada fotograma mientras dura (ver ZoomAnchor.flying).
    else if (!ripple) combinedClickable(interactionSource = interactionSource, indication = null, onClick = onClick ?: {}, onLongClick = onLongClick)
    else combinedClickable(interactionSource = interactionSource, indication = QuietRipple, onClick = onClick ?: {}, onLongClick = onLongClick)

/**
 * La onda de pulsación de siempre (la de Material del tema), que **desaparece mientras hay un menú de vidrio a la
 * vista** ([GlassMenus]). La onda se anima ~0,9 s en el hilo de render dentro de la página y en cada fotograma
 * obliga a rehacer todo el vidrio de la ventana principal (barra, miniplayer, botones de cabecera, borde); si a
 * la vez se abre un menú, que vive en otra ventana con el mismo hilo de render, las dos compiten (medido el
 * 2026-12-04 con el ⋯ de una fila: la ventana principal dibujaba 22–24 fotogramas en los primeros 380 ms del
 * menú; sin la onda, 2–3). El nodo se quita y se repone sin recomponer.
 */
private object QuietRipple : androidx.compose.foundation.IndicationNodeFactory {
    private val ripple = androidx.compose.material3.ripple()
    override fun create(interactionSource: androidx.compose.foundation.interaction.InteractionSource): androidx.compose.ui.node.DelegatableNode =
        QuietRippleNode(ripple, interactionSource)
    override fun equals(other: Any?) = other === this
    override fun hashCode() = 7243
}

private class QuietRippleNode(
    private val factory: androidx.compose.foundation.IndicationNodeFactory,
    private val source: androidx.compose.foundation.interaction.InteractionSource,
) : androidx.compose.ui.node.DelegatingNode() {
    private var inner: androidx.compose.ui.node.DelegatableNode? = null
    override fun onAttach() {
        // Ya, no en la corrutina: el nodo se crea con el primer toque y la onda tiene que estar escuchando antes
        // de que llegue la pulsación.
        if (GlassMenus.open == 0) inner = delegate(factory.create(source))
        coroutineScope.launch {
            androidx.compose.runtime.snapshotFlow { GlassMenus.open > 0 }.collect { menu ->
                if (menu) inner?.let { undelegate(it); inner = null }
                else if (inner == null) inner = delegate(factory.create(source))
            }
        }
    }
    override fun onDetach() { inner?.let { undelegate(it) }; inner = null }
}

/**
 * Slider fino de iOS: sin pulgar, la pista se ensancha mientras se arrastra
 * (HIG materials.md: control transitorio). Accesible como barra de progreso ajustable.
 */
@Composable
fun ThinSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    onValueChangeFinished: () -> Unit = {},
    activeColor: Color,
    inactiveColor: Color,
    description: String,
) {
    var dragging by remember { mutableStateOf(false) }
    val change by rememberUpdatedState(onValueChange)
    val finished by rememberUpdatedState(onValueChangeFinished)
    val thickness by animateDpAsState(if (dragging) 11.dp else 7.dp, label = "grosor")
    // Box normal (no BoxWithConstraints): los menús de vidrio miden el ancho de sus hijos con
    // medidas intrínsecas, que un SubcomposeLayout no admite (cerraba la app al abrir el menú del equipo).
    Box(
        modifier.fillMaxWidth().height(44.dp)
            .semantics {
                contentDescription = description
                progressBarRangeInfo = ProgressBarRangeInfo(value.coerceIn(0f, 1f), 0f..1f)
                setProgress { change(it.coerceIn(0f, 1f)); finished(); true }
            }
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    dragging = true
                    change((down.position.x / size.width).coerceIn(0f, 1f))
                    drag(down.id) { c ->
                        change((c.position.x / size.width).coerceIn(0f, 1f))
                        c.consume()
                    }
                    dragging = false
                    finished()
                }
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(Modifier.fillMaxWidth().height(thickness).clip(CircleShape).background(inactiveColor)) {
            Box(Modifier.fillMaxWidth(value.coerceIn(0f, 1f)).fillMaxHeight().background(activeColor))
        }
    }
}

/** Botón en píldora de 48 dp (Play/Shuffle de Apple Music). */
@Composable
fun PillButton(
    text: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    background: Color = Apple.colors.fill,
    content: Color = Apple.colors.label,
) {
    Row(
        modifier.height(48.dp).clip(CircleShape).background(background)
            .combinedClickableCompat(onClick = onClick)
            .semantics { role = Role.Button },
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = content, modifier = Modifier.size(24.dp))
        Text(text, style = Apple.type.headline, color = content, modifier = Modifier.padding(start = 6.dp))
    }
}

/** Si el fallo es de conexión (red, tiempo agotado…) y no una respuesta de Cider con error. */
fun Throwable?.isConnectionProblem(): Boolean =
    this != null && generateSequence(this) { it.cause }.take(8).any {
        it !is cider.remote.CiderException && (it is java.io.IOException || it is kotlinx.coroutines.TimeoutCancellationException)
    }

/**
 * Error al cargar una pantalla (pedido del usuario el 2026-12-02: "un mensaje de error corto y un icono", nada de la
 * excepción con la IP y la URL). Como `ContentUnavailableView` de iOS: icono gris, título, una frase y "Reintentar".
 * Sin conexión con Cider: wifi tachado, "No se puede conectar con Cider" y además "Ver qué falla" (el diagnóstico).
 * Si Cider respondió con error: triángulo, [title] de la pantalla ("No se pudo cargar Inicio"…) y una frase genérica.
 */
@Composable
fun LoadError(error: Throwable?, title: String, modifier: Modifier = Modifier, onRetry: () -> Unit = { cider.remote.app.ui.LoadRetry.count++ }) {
    val offline = error.isConnectionProblem()
    Column(
        modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 56.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(if (offline) ConnectionIcons.LoadOffline else ConnectionIcons.LoadFailed, null, tint = Apple.colors.secondaryLabel, modifier = Modifier.size(44.dp))
        Spacer(Modifier.height(14.dp))
        Text(
            if (offline) stringResource(R.string.status_offline) else title,
            style = Apple.type.title3, color = Apple.colors.label, textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            stringResource(if (offline) R.string.load_offline_body else R.string.load_failed_body),
            style = Apple.type.subhead, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 320.dp),
        )
        Spacer(Modifier.height(18.dp))
        // Al tocar "Reintentar", la rueda de rayitas un segundo dentro de la cápsula: así se nota que hizo algo aunque
        // vuelva a fallar enseguida (idea de la sesión de iOS, aprobada por el usuario).
        var retrying by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
        androidx.compose.runtime.LaunchedEffect(retrying) { if (retrying) { kotlinx.coroutines.delay(1_000); retrying = false } }
        Box(
            Modifier.clip(CircleShape).background(Apple.colors.fill)
                .combinedClickableCompat(onClick = { if (!retrying) { retrying = true; onRetry() } })
                .semantics { role = Role.Button }.padding(horizontal = 18.dp, vertical = 9.dp),
            contentAlignment = Alignment.Center,
        ) {
            // El texto sigue midiendo el botón (invisible mientras gira) para que no cambie de tamaño.
            Text(
                stringResource(R.string.action_retry), style = Apple.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                color = if (retrying) Color.Transparent else Apple.colors.accentText,
            )
            if (retrying) ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(18.dp))
        }
        if (offline) Text(
            stringResource(R.string.trouble_see), style = Apple.type.subhead, color = Apple.colors.accentText,
            modifier = Modifier.padding(top = 6.dp).clip(CircleShape)
                .combinedClickableCompat(onClick = { ConnectionDoctor.open = true })
                .semantics { role = Role.Button }.padding(horizontal = 12.dp, vertical = 8.dp),
        )
    }
}

/** Mensaje de estado vacío o de error, centrado. */
@Composable
fun EmptyState(title: String, message: String? = null, modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(title, style = Apple.type.title3, color = Apple.colors.label)
        if (message != null) Text(message, style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
    }
}
