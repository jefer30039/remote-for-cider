package cider.remote.app.ui.pairing

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DesktopMac
import androidx.compose.material.icons.rounded.Cable
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.MusicOff
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import cider.remote.app.ui.SplashExit
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.withFrameNanos
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import cider.remote.CiderEndpoint
import cider.remote.CiderPairing
import cider.remote.PairingResult
import cider.remote.Scope
import cider.remote.app.R
import cider.remote.app.app
import cider.remote.app.data.SavedConnection
import cider.remote.app.ui.Apple
import cider.remote.app.ui.components.AppIcon
import cider.remote.app.ui.components.combinedClickableCompat
import cider.remote.app.ui.components.Trouble
import cider.remote.app.ui.components.TroubleCard
import cider.remote.app.ui.components.troubleAt
import cider.remote.app.ui.components.CardDark
import cider.remote.app.ui.components.SheetDark
import cider.remote.app.ui.components.SettingsFooter
import cider.remote.app.ui.components.SettingsGroup
import cider.remote.app.ui.components.SettingsLink
import cider.remote.app.ui.components.SettingsSeparator
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Lo que Cider espera a que se apruebe el emparejamiento antes de responder 408 (`AUTH_REQUEST_TIMEOUT`). */
private const val PairingTimeoutSec = 120

/** Puerto del puente en el PC (puente/cider-puente@.service), no el de Cider. */
private const val BRIDGE_PORT = 10768

/** Permisos que se piden a Cider; `account` da las credenciales de MusicKit para favoritos y biblioteca (2026-11-30). */
val PairingScopes = setOf(Scope.Playback, Scope.Queue, Scope.Library, Scope.Audio, Scope.Account)

/**
 * Bienvenida y emparejamiento como pantalla de presentación (pedido del usuario el 2026-11-29: "igual que Acerca
 * de, con el botón de emparejar abajo"): en el centro, el icono de vidrio, el nombre y una línea, como la cabecera
 * de [cider.remote.app.ui.components.AboutSheet] y con su mismo fondo agrupado; abajo, el estado de la búsqueda en
 * una línea, "Emparejar con Cider" en cápsula y, debajo, escribir la dirección a mano (en una hoja). El aviso del
 * puente sale encima del botón si no aparece el PC.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PairingScreen(onPaired: (SavedConnection) -> Unit) {
    val http = LocalContext.current.app.http
    // Mensajes que se arman fuera de la composición (en corrutinas).
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    var host by rememberSaveable { mutableStateOf("") }
    var port by rememberSaveable { mutableStateOf(BRIDGE_PORT.toString()) }
    var token by rememberSaveable { mutableStateOf("") }
    var manual by rememberSaveable { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    // Buscar Cider en la red al abrir: rellena la IP si no la has tocado.
    val finder = LocalContext.current.app.pcFinder
    var hostEdited by rememberSaveable { mutableStateOf(false) }
    var scanning by remember { mutableStateOf(false) }
    // Sin PC a la vista (búsqueda sin resultado o conexión fallida): qué falla, comprobado paso a paso.
    var trouble by remember { mutableStateOf<Trouble?>(null) }
    var job by remember { mutableStateOf<Job?>(null) }
    val waiting = job?.isActive == true
    fun scan(force: Boolean) = scope.launch {
        scanning = true
        trouble = null
        val result = finder.scan(port.toIntOrNull() ?: BRIDGE_PORT)
        scanning = false
        val vpn = finder.vpnActive()
        val found = result.cider
        if (found != null && (force || !hostEdited)) host = found
        // Con el puente a la vista pero Cider cerrado, se rellena su dirección: al abrir Cider basta con emparejar.
        if (found == null && result.bridgeOnly != null && (force || !hostEdited)) host = result.bridgeOnly
        trouble = when {
            found != null -> null
            !result.localNetwork -> Trouble.NoNetwork(vpn)
            result.bridgeOnly != null -> Trouble.CiderClosed(result.bridgeOnly, vpn)
            host.isEmpty() || !hostEdited -> Trouble.NoBridge(vpn)
            // Dirección escrita a mano que la búsqueda no encuentra: qué responde en ella (antes no decía nada y
            // la línea de estado enseñaba "Cider en IP" aunque no respondiera; lo vio la sesión de iOS).
            else -> finder.troubleAt(host, port.toIntOrNull() ?: BRIDGE_PORT)
        }
    }
    LaunchedEffect(Unit) { scan(force = false) }

    fun endpoint() = CiderEndpoint(host, port.toIntOrNull() ?: CiderEndpoint.DEFAULT_PORT)
    fun pair() {
        val endpoint = endpoint()
        message = resources.getString(R.string.pairing_allow_hint)
        job = scope.launch {
            val result = CiderPairing(http).request(endpoint, "Remote for Cider (Android)", PairingScopes)
            job = null
            message = when (result) {
                is PairingResult.Approved -> { onPaired(SavedConnection(endpoint, result.token)); null }
                PairingResult.Denied -> resources.getString(R.string.pairing_denied)
                PairingResult.TimedOut -> resources.getString(R.string.pairing_timed_out)
                is PairingResult.TryLater -> result.retryAfterSec
                    ?.let { resources.getString(R.string.pairing_try_later_seconds, it) }
                    ?: resources.getString(R.string.pairing_try_later)
                is PairingResult.Failed -> {
                    android.util.Log.w("Emparejamiento", "Falló la petición a ${endpoint.host}:${endpoint.port}", result.error)
                    // Se mira qué responde en esa dirección para decir qué falla en vez de un error genérico.
                    trouble = finder.troubleAt(host, port.toIntOrNull() ?: BRIDGE_PORT)
                    if (trouble == null) resources.getString(R.string.pairing_failed, host, port) else null
                }
            }
        }
    }

    val background = if (Apple.colors.isDark) Color.Black else Apple.colors.groupedBackground
    Box(Modifier.fillMaxSize().background(background), contentAlignment = Alignment.TopCenter) {
        WelcomeGlow(Modifier.fillMaxWidth().fillMaxHeight(0.7f))
        // En tablet, ancho de lectura (HIG layout.md › Adaptability).
        HeaderAndBottom(
            Modifier.widthIn(max = 560.dp).fillMaxSize().statusBarsPadding().navigationBarsPadding()
                .padding(horizontal = 28.dp),
        ) {
            // Presentación: icono, nombre y una línea, a una altura fija (ver HeaderAndBottom).
            Column(
                Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // Destino de la nota de la pantalla de arranque: espera oculto mientras vuela hacia aquí.
                val hidden = SplashExit.hideTarget.value
                val iconAlpha by animateFloatAsState(if (hidden) 0f else 1f, if (hidden) snap() else tween(280), label = "icono")
                DisposableEffect(Unit) { onDispose { SplashExit.target = null } }
                AppIcon(
                    80.dp, 18.dp,
                    // Sin capa intermedia: con alfa < 1 la capa normal recorta la sombra (que se sale del icono) y al
                    // llegar a 1 la sombra entera aparecía de golpe (se veía en claro).
                    Modifier.graphicsLayer { alpha = iconAlpha; compositingStrategy = CompositingStrategy.ModulateAlpha }
                        .onGloballyPositioned { SplashExit.target = it.boundsInWindow().let { b -> android.graphics.RectF(b.left, b.top, b.right, b.bottom) } },
                )
                Spacer(Modifier.height(12.dp))
                Text("Remote for Cider", style = Apple.type.title2, color = Apple.colors.label, textAlign = TextAlign.Center)
                Spacer(Modifier.height(6.dp))
                Text(
                    stringResource(R.string.pairing_subtitle), style = Apple.type.body, color = Apple.colors.secondaryLabel,
                    textAlign = TextAlign.Center,
                )
            }

            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                trouble?.takeIf { !scanning && !waiting }?.let { TroubleCard(it, port.toIntOrNull() ?: BRIDGE_PORT) { message = null; scan(force = true) } }
                message?.let {
                    Text(it, style = Apple.type.footnote, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Center)
                }
                // Esperando la respuesta en Cider: cuánto queda de los 2 minutos que da Cider (AUTH_REQUEST_TIMEOUT).
                if (waiting) {
                    var left by remember { androidx.compose.runtime.mutableIntStateOf(PairingTimeoutSec) }
                    LaunchedEffect(Unit) {
                        val end = System.currentTimeMillis() + PairingTimeoutSec * 1000L
                        while (true) {
                            left = ((end - System.currentTimeMillis()) / 1000).toInt().coerceAtLeast(0)
                            kotlinx.coroutines.delay(500)
                        }
                    }
                    Text(
                        stringResource(R.string.pairing_time_left, "%d:%02d".format(left / 60, left % 60)),
                        style = Apple.type.footnote.copy(fontFeatureSettings = "tnum"), color = Apple.colors.tertiaryLabel,
                    )
                } else if (message == null && trouble == null && host.isNotBlank() && !scanning) {
                    // Antes de emparejar: que no pille por sorpresa el diálogo de permisos que sale en el PC.
                    Text(stringResource(R.string.pairing_before_hint), style = Apple.type.footnote, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Center)
                }
                StatusLine(scanning = scanning, address = host.takeIf { it.isNotBlank() }?.let { "$it:$port" }, failed = trouble != null) {
                    if (!scanning && !waiting) { message = null; scan(force = true) }
                }
                PairButton(waiting = waiting, enabled = host.isNotBlank() && port.isNotBlank() && !waiting) { pair() }
                Text(
                    stringResource(R.string.pairing_manual), style = Apple.type.body,
                    color = if (waiting) Apple.colors.tertiaryLabel else Apple.colors.accentText,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.clip(CircleShape)
                        .combinedClickableCompat(onClick = { if (!waiting) manual = true })
                        .semantics { role = Role.Button }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                )
            }
        }
    }

    if (manual) {
        val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        fun close(then: () -> Unit = {}) { scope.launch { state.hide() }.invokeOnCompletion { manual = false; then() } }
        ModalBottomSheet(
            onDismissRequest = { manual = false }, sheetState = state,
            containerColor = if (Apple.colors.isDark) SheetDark else Apple.colors.groupedBackground,
            shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
            dragHandle = null,
        ) {
            Column(
                Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = 24.dp, vertical = 24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    stringResource(R.string.pairing_manual), style = Apple.type.headline, color = Apple.colors.label,
                    textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
                )
                Field(stringResource(R.string.pairing_field_address), host, { host = it.trim(); hostEdited = true; trouble = null; message = null }, KeyboardType.Uri, enabled = !waiting)
                Field(stringResource(R.string.pairing_field_port), port, { port = it.filter(Char::isDigit) }, KeyboardType.Number, enabled = !waiting)
                Field(stringResource(R.string.pairing_field_token), token, { token = it.trim() }, KeyboardType.Password, enabled = !waiting, secret = true)
                Spacer(Modifier.height(4.dp))
                val canPair = host.isNotBlank() && port.isNotBlank() && !waiting
                PairButton(waiting = false, enabled = canPair) { close { pair() } }
                val canConnect = host.isNotBlank() && token.isNotBlank() && !waiting
                Text(
                    stringResource(R.string.pairing_connect_token), style = Apple.type.body,
                    color = if (canConnect) Apple.colors.accentText else Apple.colors.tertiaryLabel,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                        .combinedClickableCompat(onClick = { if (canConnect) close { onPaired(SavedConnection(endpoint(), token)) } })
                        .padding(vertical = 8.dp),
                )
            }
        }
    }
}

/** Dónde queda el centro del icono de la bienvenida, en fracción del alto disponible (como iOS, commit 46abf25). */
private const val HeaderIconAt = 0.4f

/**
 * Cabecera (icono, nombre y frase) arriba y el bloque de estado y botones abajo. Antes la cabecera se centraba en lo
 * que dejaba el bloque de abajo, que crece con la fila de problema, el mensaje, la cuenta atrás o el aviso previo, y
 * al cambiar de estado la cabecera saltaba (lo vio el usuario en iOS). Ahora el centro del icono queda siempre al
 * [HeaderIconAt] del alto y solo sube si el bloque de abajo no le deja sitio.
 */
@Composable
private fun HeaderAndBottom(modifier: Modifier, content: @Composable () -> Unit) {
    androidx.compose.ui.layout.Layout(content, modifier) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val bottom = measurables[1].measure(loose)
        val header = measurables[0].measure(loose)
        val height = constraints.maxHeight
        val iconCenter = 40.dp.roundToPx()  // el icono de 80 dp va el primero de la cabecera
        val gap = 16.dp.roundToPx()
        val wanted = (height * HeaderIconAt).toInt() - iconCenter
        val top = minOf(wanted, height - bottom.height - gap - header.height).coerceAtLeast(0)
        layout(constraints.maxWidth, height) {
            header.placeRelative((constraints.maxWidth - header.width) / 2, top)
            bottom.placeRelative((constraints.maxWidth - bottom.width) / 2, height - bottom.height)
        }
    }
}

/** Estado de la búsqueda en una línea centrada (buscando / Cider en su dirección / no encontrado) con "Buscar de nuevo". */
@Composable
private fun StatusLine(scanning: Boolean, address: String?, failed: Boolean, onSearch: () -> Unit) {
    Row(
        Modifier.heightIn(min = 36.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        when {
            scanning -> {
                cider.remote.app.ui.components.ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.pairing_looking), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
            }
            address != null && failed -> {
                Icon(Icons.Rounded.WifiOff, null, tint = Apple.colors.secondaryLabel, modifier = Modifier.size(18.dp))
                Text(stringResource(R.string.pairing_unreachable_at, address), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
            }
            address != null -> {
                Icon(Icons.Filled.DesktopMac, null, tint = Apple.colors.accent, modifier = Modifier.size(18.dp))
                Text(stringResource(R.string.pairing_found_at, address), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
            }
            else -> {
                Icon(Icons.Rounded.WifiOff, null, tint = Apple.colors.secondaryLabel, modifier = Modifier.size(18.dp))
                Text(stringResource(R.string.pairing_not_found_short), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
            }
        }
        if (!scanning) {
            val description = stringResource(R.string.pairing_search_again)
            Box(
                Modifier.size(36.dp).clip(CircleShape).combinedClickableCompat(onClick = onSearch)
                    .semantics { contentDescription = description; role = Role.Button },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.Refresh, null, tint = Apple.colors.accentText, modifier = Modifier.size(20.dp)) }
        }
    }
}


/**
 * Luces de colores suaves que se mueven despacio en la parte de arriba de la bienvenida (pedido del usuario con una
 * captura de Playlist Playground de Apple Music, donde las luces van abajo). Cuatro manchas radiales con los
 * colores de la app (el azul del icono, violeta, rosa y celeste) que dan vueltas en ciclos de 13–23 s y se funden
 * hacia abajo con el fondo (máscara `DstIn` en una capa propia). El reloj se lee al dibujar: no recompone nada.
 */
@Composable
private fun WelcomeGlow(modifier: Modifier) {
    val dark = Apple.colors.isDark
    val time = remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) {
        val start = withFrameNanos { it }
        while (true) { withFrameNanos { now -> time.longValue = now - start }; delay(30) }
    }
    val alpha = if (dark) 0.28f else 0.32f
    Box(
        modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawBehind {
            val t = time.longValue / 1e9f
            val w = size.width; val h = size.height
            for (i in GlowColors.indices) {
                val th = t * (2f * PI.toFloat() / GlowPeriods[i]) + GlowPhases[i]
                val cx = w * (0.5f + 0.42f * cos(th))
                val cy = h * (0.3f + 0.22f * sin(th * 1.3f + GlowPhases[i]))
                // En tablet apaisada el ancho es mucho mayor que el alto de la zona: con el radio según el ancho las
                // manchas la llenaban entera y el fundido se veía como una línea. Se acota con el alto.
                val r = minOf(w * 0.62f, h * 0.75f) * (1f + 0.19f * sin(th * 0.7f))
                val c = GlowColors[i]
                drawCircle(Brush.radialGradient(listOf(c.copy(alpha = alpha), c.copy(alpha = 0f)), Offset(cx, cy), r), r, Offset(cx, cy))
            }
            // Se funde con el fondo hacia abajo con una curva suave de muchos tramos: con dos tramos rectos (opaco
            // hasta el 45 % y luego lineal) el quiebre se veía como una línea, sobre todo en tablet en oscuro.
            drawRect(Brush.verticalGradient(colorStops = GlowMask), blendMode = BlendMode.DstIn)
        },
    )
}

private val GlowColors = listOf(Color(0xFF0090FC), Color(0xFF8A5CFF), Color(0xFFFF4F8B), Color(0xFF3FD0FF))
private val GlowPeriods = floatArrayOf(17f, 23f, 13f, 19f)
private val GlowPhases = floatArrayOf(0f, 2.1f, 4.0f, 5.3f)
/** Máscara del fundido: 1 − smoothstep(0,1; 1) en 25 tramos. */
private val GlowMask: Array<Pair<Float, Color>> = Array(25) { i ->
    val f = i / 24f
    val x = ((f - 0.1f) / 0.9f).coerceIn(0f, 1f)
    val k = 1f - x * x * (3f - 2f * x)
    f to Color.Black.copy(alpha = k)
}

/** "Emparejar con Cider" en cápsula de 50 dp (iOS: `.glassProminent` con el acento); esperando, gris con rueda. */
@Composable
private fun PairButton(waiting: Boolean, enabled: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape)
            .background(if (enabled) Apple.colors.accent else Apple.colors.fill)
            .combinedClickableCompat(onClick = { if (enabled) onClick() })
            .semantics { role = Role.Button },
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (waiting) {
            cider.remote.app.ui.components.ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(18.dp))
            Spacer(Modifier.size(8.dp))
        }
        Text(
            stringResource(if (waiting) R.string.pairing_waiting_short else R.string.pairing_pair),
            style = Apple.type.headline,
            color = if (enabled) Color.White else Apple.colors.secondaryLabel,
        )
    }
}

/** Campo con borde redondeado (`.roundedBorder` de iOS): el nombre va dentro mientras está vacío. */
@Composable
private fun Field(
    placeholder: String,
    value: String,
    onChange: (String) -> Unit,
    type: KeyboardType,
    enabled: Boolean,
    secret: Boolean = false,
) {
    val shape = RoundedCornerShape(8.dp)
    BasicTextField(
        value = value, onValueChange = onChange, singleLine = true, enabled = enabled,
        textStyle = Apple.type.body.copy(color = if (enabled) Apple.colors.label else Apple.colors.secondaryLabel),
        cursorBrush = SolidColor(Apple.colors.accent),
        keyboardOptions = KeyboardOptions(keyboardType = type),
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        modifier = Modifier.fillMaxWidth(),
        decorationBox = { inner ->
            Box(
                Modifier.fillMaxWidth().clip(shape).background(if (Apple.colors.isDark) Apple.colors.fill else Color.White)
                    .border(0.5.dp, Apple.colors.separator, shape).heightIn(min = 40.dp).padding(horizontal = 12.dp, vertical = 9.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                if (value.isEmpty()) Text(placeholder, style = Apple.type.body, color = Apple.colors.tertiaryLabel)
                inner()
            }
        },
    )
}
