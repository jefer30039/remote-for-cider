package cider.remote.app.ui.pairing

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.filled.DesktopMac
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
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
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Puerto del puente en el PC (puente/cider-puente@.service), no el de Cider. */
private const val BRIDGE_PORT = 10768

private val SCOPES = setOf(Scope.Playback, Scope.Queue, Scope.Library, Scope.Audio)

/**
 * Bienvenida y emparejamiento, copiada de la versión de iOS (`ConnectView.swift`, capturas del simulador de
 * iOS 27 del 2026-11-28): icono, nombre y una línea; tarjeta de estado (buscando / Cider encontrado con su
 * dirección / no encontrado, con "Buscar de nuevo"); "Emparejar con Cider" en cápsula; aviso del puente si no
 * aparece el PC; y la dirección (y un token, opcional) a mano en un desplegable.
 */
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
    // Sin PC a la vista (búsqueda sin resultado o conexión fallida): lo más probable es que falte el puente.
    var bridgeHint by rememberSaveable { mutableStateOf(false) }
    var job by remember { mutableStateOf<Job?>(null) }
    val waiting = job?.isActive == true
    fun scan(force: Boolean) = scope.launch {
        scanning = true
        val found = finder.find(port.toIntOrNull() ?: BRIDGE_PORT, token = null)
        scanning = false
        if (found != null && (force || !hostEdited)) host = found
        bridgeHint = found == null && host.isEmpty()
    }
    LaunchedEffect(Unit) { scan(force = false) }

    fun endpoint() = CiderEndpoint(host, port.toIntOrNull() ?: CiderEndpoint.DEFAULT_PORT)
    fun pair() {
        val endpoint = endpoint()
        message = resources.getString(R.string.pairing_allow_hint)
        job = scope.launch {
            val result = CiderPairing(http).request(endpoint, "Remote for Cider (Android)", SCOPES)
            job = null
            message = when (result) {
                is PairingResult.Approved -> { onPaired(SavedConnection(endpoint, result.token)); null }
                PairingResult.Denied -> resources.getString(R.string.pairing_denied)
                PairingResult.TimedOut -> resources.getString(R.string.pairing_timed_out)
                is PairingResult.TryLater -> result.retryAfterSec
                    ?.let { resources.getString(R.string.pairing_try_later_seconds, it) }
                    ?: resources.getString(R.string.pairing_try_later)
                is PairingResult.Failed -> { bridgeHint = true; resources.getString(R.string.pairing_failed, host, port) }
            }
        }
    }

    // En tablet, contenido centrado con ancho de lectura (HIG layout.md › Adaptability).
    Box(Modifier.fillMaxSize().background(Apple.colors.background), contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier.widthIn(max = 560.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                .statusBarsPadding().navigationBarsPadding().imePadding()
                .padding(start = 28.dp, end = 28.dp, top = 40.dp, bottom = 40.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            AppIcon(88.dp, 20.dp)
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Remote for Cider", style = Apple.type.largeTitle, color = Apple.colors.label, textAlign = TextAlign.Center)
                Text(
                    stringResource(R.string.pairing_subtitle), style = Apple.type.body, color = Apple.colors.secondaryLabel,
                    textAlign = TextAlign.Center,
                )
            }

            StatusCard(scanning = scanning, address = host.takeIf { it.isNotBlank() }?.let { "$it:$port" }) {
                if (!scanning && !waiting) { message = null; scan(force = true) }
            }

            PairButton(waiting = waiting, enabled = host.isNotBlank() && port.isNotBlank() && !waiting) { pair() }

            message?.let {
                Text(it, style = Apple.type.footnote, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Center)
            }

            if (bridgeHint && !scanning && !waiting) BridgeCard()

            Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                val turn by animateFloatAsState(if (manual) 90f else 0f, label = "chevron")
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 44.dp).combinedClickableCompat(onClick = { manual = !manual }, ripple = false)
                        .semantics { role = Role.Button },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(stringResource(R.string.pairing_manual), style = Apple.type.body, color = Apple.colors.label, modifier = Modifier.weight(1f))
                    Icon(
                        Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Apple.colors.label,
                        modifier = Modifier.size(24.dp).rotate(turn),
                    )
                }
                AnimatedVisibility(manual) {
                    Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Field(stringResource(R.string.pairing_field_address), host, { host = it.trim(); hostEdited = true }, KeyboardType.Uri, enabled = !waiting)
                        Field(stringResource(R.string.pairing_field_port), port, { port = it.filter(Char::isDigit) }, KeyboardType.Number, enabled = !waiting)
                        Field(stringResource(R.string.pairing_field_token), token, { token = it.trim() }, KeyboardType.Password, enabled = !waiting, secret = true)
                        val canConnect = host.isNotBlank() && token.isNotBlank() && !waiting
                        Text(
                            stringResource(R.string.pairing_connect_token), style = Apple.type.body,
                            color = if (canConnect) Apple.colors.accentText else Apple.colors.tertiaryLabel,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                                .combinedClickableCompat(onClick = { if (canConnect) onPaired(SavedConnection(endpoint(), token)) })
                                .padding(vertical = 8.dp),
                        )
                    }
                }
            }
        }
    }
}

/** Tarjeta de estado (en iOS, `.glassEffect` con esquinas de 18): buscando, encontrado o no encontrado. */
@Composable
private fun StatusCard(scanning: Boolean, address: String?, onSearch: () -> Unit) {
    val dark = Apple.colors.isDark
    val shape = RoundedCornerShape(18.dp)
    Row(
        Modifier.fillMaxWidth()
            .then(if (dark) Modifier else Modifier.shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.25f), spotColor = Color.Black.copy(alpha = 0.12f)))
            .clip(shape).background(if (dark) Apple.colors.fill else Color.White)
            .border(0.5.dp, Apple.colors.circleBorder, shape)
            .heightIn(min = 72.dp).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        when {
            scanning -> {
                CircularProgressIndicator(Modifier.size(18.dp), color = Apple.colors.secondaryLabel, strokeWidth = 2.dp)
                Text(stringResource(R.string.pairing_looking), style = Apple.type.body, color = Apple.colors.label, modifier = Modifier.weight(1f))
            }
            address != null -> {
                Icon(Icons.Filled.DesktopMac, null, tint = Apple.colors.accent, modifier = Modifier.size(24.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(stringResource(R.string.pairing_found), style = Apple.type.headline, color = Apple.colors.label)
                    Text(address, style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
                }
            }
            else -> {
                Icon(Icons.Rounded.WifiOff, null, tint = Apple.colors.secondaryLabel, modifier = Modifier.size(22.dp))
                Text(stringResource(R.string.pairing_not_found_short), style = Apple.type.body, color = Apple.colors.label, modifier = Modifier.weight(1f))
            }
        }
        if (!scanning) {
            val description = stringResource(R.string.pairing_search_again)
            Box(
                Modifier.size(36.dp).clip(CircleShape).combinedClickableCompat(onClick = onSearch)
                    .semantics { contentDescription = description; role = Role.Button },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.Refresh, null, tint = Apple.colors.accentText, modifier = Modifier.size(24.dp)) }
        }
    }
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

/** Para quien no encuentra el PC: casi siempre falta el puente (sin él Cider no es accesible por la red). */
@Composable
private fun BridgeCard() {
    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
    val url = stringResource(R.string.pairing_bridge_url)
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
            .background(if (Apple.colors.isDark) Apple.colors.fill else Apple.colors.groupedBackground).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(stringResource(R.string.pairing_bridge_title), style = Apple.type.headline, color = Apple.colors.label)
        Text(stringResource(R.string.pairing_bridge_body), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
        Text(
            stringResource(R.string.pairing_bridge_action), style = Apple.type.subhead.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold),
            color = Apple.colors.accentText,
            modifier = Modifier.clip(RoundedCornerShape(6.dp)).combinedClickableCompat(onClick = { uriHandler.openUri(url) }),
        )
    }
}
