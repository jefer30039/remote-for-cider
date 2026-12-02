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
import cider.remote.app.ui.components.CardDark
import cider.remote.app.ui.components.SheetDark
import cider.remote.app.ui.components.SettingsFooter
import cider.remote.app.ui.components.SettingsGroup
import cider.remote.app.ui.components.SettingsLink
import cider.remote.app.ui.components.SettingsSeparator
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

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
            else -> null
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
                    // Se mira qué responde en esa dirección para decir qué falla en vez de un error genérico.
                    val p = port.toIntOrNull() ?: BRIDGE_PORT
                    val vpn = finder.vpnActive()
                    trouble = when {
                        !finder.hasLocalNetwork() -> Trouble.NoNetwork(vpn)
                        else -> when (finder.check(host, p)) {
                            cider.remote.app.data.HostCheck.Cider -> null
                            cider.remote.app.data.HostCheck.CiderClosed -> Trouble.CiderClosed(host, vpn)
                            cider.remote.app.data.HostCheck.BridgeStopped -> Trouble.BridgeStopped(host, vpn)
                            cider.remote.app.data.HostCheck.Silent -> Trouble.Silent(host, vpn)
                        }
                    }
                    if (trouble == null) resources.getString(R.string.pairing_failed, host, port) else null
                }
            }
        }
    }

    val background = if (Apple.colors.isDark) Color.Black else Apple.colors.groupedBackground
    Box(Modifier.fillMaxSize().background(background), contentAlignment = Alignment.TopCenter) {
        WelcomeGlow(Modifier.fillMaxWidth().fillMaxHeight(0.7f))
        // En tablet, ancho de lectura (HIG layout.md › Adaptability).
        Column(
            Modifier.widthIn(max = 560.dp).fillMaxSize().statusBarsPadding().navigationBarsPadding()
                .padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            // Presentación: icono, nombre y una línea, centrados en lo que deja el bloque de abajo.
            Column(
                Modifier.weight(1f).fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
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
                Field(stringResource(R.string.pairing_field_address), host, { host = it.trim(); hostEdited = true }, KeyboardType.Uri, enabled = !waiting)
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
                CircularProgressIndicator(Modifier.size(14.dp), color = Apple.colors.secondaryLabel, strokeWidth = 2.dp)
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
            CircularProgressIndicator(Modifier.size(16.dp), color = Apple.colors.secondaryLabel, strokeWidth = 2.dp)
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

/**
 * Por qué no se llega a Cider (2026-12-02, pedido del usuario: que el primer uso explique paso a paso qué falla en
 * vez de un aviso genérico). Se decide con lo que respondió la red: sin red local, nadie en el puerto del puente,
 * la máquina rechaza el puerto (puente parado), silencio (dirección, apagado o firewall) o el puente acepta y
 * cierra (Cider cerrado o con la API apagada).
 */
private sealed interface Trouble {
    val vpn: Boolean
    data class NoNetwork(override val vpn: Boolean) : Trouble
    data class NoBridge(override val vpn: Boolean) : Trouble
    data class BridgeStopped(val ip: String, override val vpn: Boolean) : Trouble
    data class Silent(val ip: String, override val vpn: Boolean) : Trouble
    data class CiderClosed(val ip: String, override val vpn: Boolean) : Trouble
}

private enum class Step { Ok, Failed, Unknown }

/**
 * Fila compacta en la bienvenida (el usuario: la tarjeta con todo el texto "se ve barato"): icono, la causa en una
 * línea y "Ver qué falla"; al tocarla se abre [TroubleSheet], con el estilo de Acerca de.
 */
@Composable
private fun TroubleCard(trouble: Trouble, port: Int, onSearch: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val look = trouble.look()
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp))
            .background(if (Apple.colors.isDark) Color(0xFF1C1C1E) else Color.White)
            .combinedClickableCompat(onClick = { open = true }).semantics { role = Role.Button }
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(36.dp).clip(CircleShape).background(look.tint.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
            Icon(look.icon, null, tint = look.tint, modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(troubleTitle(trouble), style = Apple.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = Apple.colors.label, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            Text(stringResource(R.string.trouble_see), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Apple.colors.tertiaryLabel, modifier = Modifier.size(22.dp))
    }
    if (open) TroubleSheet(trouble, port, onDismiss = { open = false }, onSearch = { open = false; onSearch() })
}

private data class TroubleLook(val icon: androidx.compose.ui.graphics.vector.ImageVector, val tint: Color)

@Composable
private fun Trouble.look(): TroubleLook = when (this) {
    is Trouble.NoNetwork -> TroubleLook(Icons.Rounded.WifiOff, Color(0xFFFF9500))
    is Trouble.NoBridge, is Trouble.BridgeStopped -> TroubleLook(Icons.Rounded.Cable, Color(0xFFFF9500))
    is Trouble.Silent -> TroubleLook(Icons.Filled.DesktopMac, Color(0xFFFF9500))
    is Trouble.CiderClosed -> TroubleLook(Icons.Rounded.MusicOff, Apple.colors.accent)
}

@Composable
private fun troubleTitle(trouble: Trouble): String = when (trouble) {
    is Trouble.NoNetwork -> stringResource(R.string.trouble_network_title)
    is Trouble.NoBridge -> stringResource(R.string.trouble_bridge_title)
    is Trouble.BridgeStopped -> stringResource(R.string.trouble_stopped_title)
    is Trouble.Silent -> stringResource(R.string.trouble_silent_title)
    is Trouble.CiderClosed -> stringResource(R.string.trouble_cider_title)
}

/**
 * Qué falla, como la hoja de Acerca de: cabecera con "Listo", icono grande en círculo, título y una frase; luego
 * las comprobaciones (red local → puente → Cider, con ✓/✗/○), "Qué hacer" en pasos numerados y las acciones.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TroubleSheet(trouble: Trouble, port: Int, onDismiss: () -> Unit, onSearch: () -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun close(then: () -> Unit = {}) { scope.launch { state.hide() }.invokeOnCompletion { onDismiss(); then() } }
    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
    val context = LocalContext.current
    val bridgeUrl = stringResource(R.string.pairing_bridge_url)
    val look = trouble.look()
    val subtitle = when (trouble) {
        is Trouble.NoNetwork -> stringResource(R.string.trouble_network_body)
        is Trouble.NoBridge -> stringResource(R.string.trouble_bridge_body, port)
        is Trouble.BridgeStopped -> stringResource(R.string.trouble_stopped_body, trouble.ip, port)
        is Trouble.Silent -> stringResource(R.string.trouble_silent_body, trouble.ip, port)
        is Trouble.CiderClosed -> stringResource(R.string.trouble_cider_body, trouble.ip)
    }
    val todo = when (trouble) {
        is Trouble.NoNetwork -> listOf(stringResource(R.string.trouble_do_wifi), stringResource(R.string.trouble_do_same_network))
        is Trouble.NoBridge -> listOf(stringResource(R.string.trouble_do_install), stringResource(R.string.trouble_do_same_network), stringResource(R.string.trouble_do_firewall, port))
        is Trouble.BridgeStopped -> listOf(stringResource(R.string.trouble_do_install), stringResource(R.string.trouble_do_restart))
        is Trouble.Silent -> listOf(stringResource(R.string.trouble_do_address, trouble.ip), stringResource(R.string.trouble_do_on), stringResource(R.string.trouble_do_firewall, port))
        is Trouble.CiderClosed -> listOf(stringResource(R.string.trouble_do_open_cider), stringResource(R.string.trouble_do_api), stringResource(R.string.trouble_do_search))
    }
    val steps = when (trouble) {
        is Trouble.NoNetwork -> listOf(Step.Failed, Step.Unknown, Step.Unknown)
        is Trouble.CiderClosed -> listOf(Step.Ok, Step.Ok, Step.Failed)
        else -> listOf(Step.Ok, Step.Failed, Step.Unknown)
    }
    val labels = listOf(
        stringResource(R.string.trouble_step_network),
        stringResource(R.string.trouble_step_bridge, port),
        stringResource(R.string.trouble_step_cider),
    )
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = state,
        modifier = Modifier.statusBarsPadding().padding(top = 10.dp),
        containerColor = if (Apple.colors.isDark) SheetDark else Apple.colors.groupedBackground,
        shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
        dragHandle = null,
    ) {
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxWidth().height(64.dp).padding(horizontal = 16.dp)) {
                Text(stringResource(R.string.trouble_sheet_title), style = Apple.type.headline, color = Apple.colors.label, modifier = Modifier.align(Alignment.Center))
                Text(
                    stringResource(R.string.action_done), style = Apple.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium),
                    color = Apple.colors.accentText,
                    modifier = Modifier.align(Alignment.CenterEnd).clip(CircleShape)
                        .background(if (Apple.colors.isDark) CardDark else Color.White)
                        .border(0.5.dp, Apple.colors.circleBorder, CircleShape)
                        .combinedClickableCompat(onClick = { close() }).semantics { role = Role.Button }
                        .padding(horizontal = 16.dp, vertical = 9.dp),
                )
            }
            Column(
                Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).navigationBarsPadding()
                    .padding(horizontal = 20.dp).padding(bottom = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Spacer(Modifier.height(28.dp))
                Box(Modifier.size(80.dp).clip(CircleShape).background(look.tint.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
                    Icon(look.icon, null, tint = look.tint, modifier = Modifier.size(40.dp))
                }
                Spacer(Modifier.height(14.dp))
                Text(troubleTitle(trouble), style = Apple.type.title2, color = Apple.colors.label, textAlign = TextAlign.Center)
                Spacer(Modifier.height(6.dp))
                Text(subtitle, style = Apple.type.body, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 8.dp))
                Spacer(Modifier.height(32.dp))
                Column(Modifier.widthIn(max = 560.dp)) {
                    SectionHeader(stringResource(R.string.trouble_checks))
                    SettingsGroup {
                        steps.zip(labels).forEachIndexed { i, (step, label) ->
                            if (i > 0) SettingsSeparator(start = 52.dp)
                            StepRow(step, label)
                        }
                    }
                    Spacer(Modifier.height(28.dp))
                    SectionHeader(stringResource(R.string.trouble_todo))
                    SettingsGroup {
                        todo.forEachIndexed { i, text ->
                            if (i > 0) SettingsSeparator(start = 52.dp)
                            TodoRow(i + 1, text)
                        }
                    }
                    if (trouble.vpn) SettingsFooter(stringResource(R.string.trouble_vpn))
                    Spacer(Modifier.height(28.dp))
                    SettingsGroup {
                        when (trouble) {
                            is Trouble.NoNetwork -> SettingsLink(Icons.Rounded.Wifi, stringResource(R.string.trouble_wifi_settings)) {
                                val intent = if (android.os.Build.VERSION.SDK_INT >= 29) android.content.Intent(android.provider.Settings.Panel.ACTION_WIFI)
                                else android.content.Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)
                                runCatching { context.startActivity(intent) }
                            }
                            is Trouble.CiderClosed -> Unit
                            else -> {
                                SettingsLink(Icons.Rounded.Cable, stringResource(R.string.pairing_bridge_action)) { uriHandler.openUri(bridgeUrl) }
                            }
                        }
                        if (trouble !is Trouble.CiderClosed) SettingsSeparator()
                        SettingsLink(Icons.Rounded.Refresh, stringResource(R.string.pairing_search_again)) { close(onSearch) }
                    }
                }
            }
        }
    }
}

/** Título de sección agrupada de iOS: texto pequeño gris sobre la tarjeta. */
@Composable
private fun SectionHeader(text: String) {
    Text(text, style = Apple.type.footnote, color = Apple.colors.secondaryLabel, modifier = Modifier.padding(start = 16.dp, bottom = 7.dp))
}

@Composable
private fun StepRow(step: Step, label: String) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        val (icon, tint) = when (step) {
            Step.Ok -> Icons.Rounded.CheckCircle to Color(0xFF34C759)
            Step.Failed -> Icons.Rounded.Cancel to Color(0xFFFF3B30)
            Step.Unknown -> Icons.Rounded.RadioButtonUnchecked to Apple.colors.tertiaryLabel
        }
        Icon(icon, null, tint = tint, modifier = Modifier.size(22.dp))
        Text(label, style = Apple.type.body, color = if (step == Step.Unknown) Apple.colors.tertiaryLabel else Apple.colors.label)
    }
}

@Composable
private fun TodoRow(n: Int, text: String) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(22.dp).clip(CircleShape).background(Apple.colors.accent), contentAlignment = Alignment.Center) {
            Text(n.toString(), style = Apple.type.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = Color.White)
        }
        Text(text, style = Apple.type.body, color = Apple.colors.label)
    }
}
