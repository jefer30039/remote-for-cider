package cider.remote.app.ui.components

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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DesktopMac
import androidx.compose.material.icons.rounded.Cable
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.MusicOff
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cider.remote.app.R
import cider.remote.app.app
import cider.remote.app.data.HostCheck
import cider.remote.app.data.PcFinder
import cider.remote.app.data.SavedConnection
import cider.remote.app.data.TokenStatus
import cider.remote.app.ui.Apple
import kotlinx.coroutines.launch

/**
 * Por qué no se llega a Cider (2026-12-02, pedido del usuario: que se explique paso a paso qué falla, primero en la
 * bienvenida y después también con la app ya emparejada). Se decide con lo que respondió la red: sin red local,
 * nadie en el puerto del puente, la máquina rechaza el puerto (puente parado), silencio (dirección, apagada o
 * firewall), el puente acepta y cierra (Cider cerrado o con la API apagada) o, ya emparejada, Cider responde pero no
 * acepta el token, la computadora no aparece en esta red, cambió de dirección o todo funciona.
 */
sealed interface Trouble {
    val vpn: Boolean
    data class NoNetwork(override val vpn: Boolean) : Trouble
    data class NoBridge(override val vpn: Boolean) : Trouble
    data class BridgeStopped(val ip: String, override val vpn: Boolean) : Trouble
    data class Silent(val ip: String, override val vpn: Boolean) : Trouble
    data class CiderClosed(val ip: String, override val vpn: Boolean) : Trouble
    /** Emparejada: no responde en la dirección guardada ni aparece en esta red (casi siempre: fuera de casa). */
    data class NotHere(val ip: String, override val vpn: Boolean) : Trouble
    /** Emparejada: Cider responde pero ya no acepta el token (se quitó la app en Cider). */
    data class Rejected(val ip: String, override val vpn: Boolean) : Trouble
    /** Emparejada: Cider apareció en otra dirección (la sesión se cambia a ella). */
    data class Moved(val ip: String, override val vpn: Boolean) : Trouble
    /** Emparejada: todo responde. */
    data class Working(val ip: String, override val vpn: Boolean) : Trouble
}

private enum class Step { Ok, Failed, Unknown }

/** Qué falla en [ip]:[port] según lo que conteste (bienvenida, al fallar el emparejamiento o al volver a buscar). */
suspend fun PcFinder.troubleAt(ip: String, port: Int): Trouble? {
    val vpn = vpnActive()
    if (!hasLocalNetwork()) return Trouble.NoNetwork(vpn)
    return when (check(ip, port)) {
        HostCheck.Cider -> null
        HostCheck.CiderClosed -> Trouble.CiderClosed(ip, vpn)
        HostCheck.BridgeStopped -> Trouble.BridgeStopped(ip, vpn)
        HostCheck.Silent -> Trouble.Silent(ip, vpn)
    }
}

/**
 * Diagnóstico con la app emparejada: la dirección guardada y, si no responde, la red (con el token: si Cider está
 * en otra IP es [Trouble.Moved]; si solo aparece el puente, Cider está cerrado ahí).
 */
suspend fun PcFinder.diagnose(connection: SavedConnection): Trouble {
    val host = connection.endpoint.host
    val port = connection.endpoint.port
    val vpn = vpnActive()
    if (!hasLocalNetwork()) return Trouble.NoNetwork(vpn)
    return when (check(host, port)) {
        HostCheck.Cider -> {
            // Un segundo intento si no contesta; sin respuesta, como si no respondiera (nunca "no acepta esta app").
            val status = tokenStatus(host, port, connection.token).takeUnless { it == TokenStatus.NoAnswer }
                ?: tokenStatus(host, port, connection.token)
            when (status) {
                TokenStatus.Accepted -> Trouble.Working(host, vpn)
                TokenStatus.Rejected -> Trouble.Rejected(host, vpn)
                TokenStatus.NoAnswer -> Trouble.Silent(host, vpn)
            }
        }
        HostCheck.CiderClosed -> Trouble.CiderClosed(host, vpn)
        HostCheck.BridgeStopped -> Trouble.BridgeStopped(host, vpn)
        HostCheck.Silent -> {
            find(port, connection.token, preferred = null)?.let { return Trouble.Moved(it, vpn) }
            scan(port).bridgeOnly?.let { Trouble.CiderClosed(it, vpn) } ?: Trouble.NotHere(host, vpn)
        }
    }
}

/** Abre el diagnóstico de la conexión emparejada desde cualquier sitio (miniplayer sin conexión, menú ⋮). */
object ConnectionDoctor {
    var open by mutableStateOf(false)
}

/** La hoja de [ConnectionDoctor] para la conexión emparejada: comprueba al abrirse y con "Buscar de nuevo". */
@Composable
fun ConnectionDoctorSheet(connection: SavedConnection, onRepair: () -> Unit) {
    if (!ConnectionDoctor.open) return
    val context = LocalContext.current
    val finder = context.app.pcFinder
    val session = context.app.session
    var round by remember { mutableIntStateOf(0) }
    var trouble by remember { mutableStateOf<Trouble?>(null) }
    LaunchedEffect(round, connection) {
        trouble = null
        val result = finder.diagnose(connection)
        // Si apareció en otra dirección, la sesión se cambia a ella (la misma búsqueda de siempre).
        if (result is Trouble.Moved) session.searchNow()
        trouble = result
    }
    TroubleSheet(
        trouble, connection.endpoint.port,
        onDismiss = { ConnectionDoctor.open = false },
        onSearch = { round++ },
        onRepair = { ConnectionDoctor.open = false; onRepair() },
        keepOpenOnSearch = true,
    )
}

/**
 * Fila compacta en la bienvenida (el usuario: la tarjeta con todo el texto "se ve barato"): icono, la causa en una
 * línea y "Ver qué falla"; al tocarla se abre [TroubleSheet], con el estilo de Acerca de.
 */
@Composable
fun TroubleCard(trouble: Trouble, port: Int, onSearch: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val look = trouble.look()
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp))
            .background(if (Apple.colors.isDark) SheetDark else Color.White)
            .combinedClickableCompat(onClick = { open = true }).semantics { role = Role.Button }
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(36.dp).clip(CircleShape).background(look.tint.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
            Icon(look.icon, null, tint = look.tint, modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(troubleTitle(trouble), style = Apple.type.body.copy(fontWeight = FontWeight.SemiBold), color = Apple.colors.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(stringResource(R.string.trouble_see), style = Apple.type.subhead, color = Apple.colors.secondaryLabel)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Apple.colors.tertiaryLabel, modifier = Modifier.size(22.dp))
    }
    if (open) TroubleSheet(trouble, port, onDismiss = { open = false }, onSearch = { open = false; onSearch() })
}

private data class TroubleLook(val icon: ImageVector, val tint: Color)

private val Orange = Color(0xFFFF9500)
private val Green = Color(0xFF34C759)
private val Red = Color(0xFFFF3B30)

@Composable
private fun Trouble.look(): TroubleLook = when (this) {
    is Trouble.NoNetwork -> TroubleLook(ConnectionIcons.NoNetwork, Orange)
    is Trouble.NoBridge, is Trouble.BridgeStopped -> TroubleLook(ConnectionIcons.Bridge, Orange)
    is Trouble.Silent, is Trouble.NotHere -> TroubleLook(ConnectionIcons.Computer, Orange)
    is Trouble.CiderClosed -> TroubleLook(ConnectionIcons.CiderClosed, Apple.colors.accent)
    is Trouble.Rejected -> TroubleLook(ConnectionIcons.Key, Orange)
    is Trouble.Moved, is Trouble.Working -> TroubleLook(ConnectionIcons.Working, Green)
}

@Composable
private fun troubleTitle(trouble: Trouble): String = when (trouble) {
    is Trouble.NoNetwork -> stringResource(R.string.trouble_network_title)
    is Trouble.NoBridge -> stringResource(R.string.trouble_bridge_title)
    is Trouble.BridgeStopped -> stringResource(R.string.trouble_stopped_title)
    is Trouble.Silent -> stringResource(R.string.trouble_silent_title)
    is Trouble.CiderClosed -> stringResource(R.string.trouble_cider_title)
    is Trouble.NotHere -> stringResource(R.string.trouble_nothere_title)
    is Trouble.Rejected -> stringResource(R.string.trouble_rejected_title)
    is Trouble.Moved -> stringResource(R.string.trouble_moved_title)
    is Trouble.Working -> stringResource(R.string.trouble_ok_title)
}

/**
 * Qué falla, como la hoja de Acerca de: cabecera con "Listo", icono grande en círculo, título y una frase; luego
 * las comprobaciones (red local → puente → Cider, con ✓/✗/○), "Qué hacer" en pasos numerados y las acciones.
 * Con [trouble] null, comprobando. [onRepair]: volver a emparejar (solo con [Trouble.Rejected]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TroubleSheet(
    trouble: Trouble?, port: Int, onDismiss: () -> Unit, onSearch: () -> Unit,
    onRepair: (() -> Unit)? = null, keepOpenOnSearch: Boolean = false,
) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun close(then: () -> Unit = {}) { scope.launch { state.hide() }.invokeOnCompletion { onDismiss(); then() } }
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
                    stringResource(R.string.action_done), style = Apple.type.body.copy(fontWeight = FontWeight.Medium),
                    color = Apple.colors.accentText,
                    modifier = Modifier.align(Alignment.CenterEnd).clip(CircleShape)
                        .background(if (Apple.colors.isDark) CardDark else Color.White)
                        .border(0.5.dp, Apple.colors.circleBorder, CircleShape)
                        .combinedClickableCompat(onClick = { close() }).semantics { role = Role.Button }
                        .padding(horizontal = 16.dp, vertical = 9.dp),
                )
            }
            if (trouble == null) {
                Column(Modifier.fillMaxWidth().padding(top = 120.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    // La misma rueda de rayitas que al actualizar la Biblioteca (pedido del usuario).
                    ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(34.dp))
                    Spacer(Modifier.height(16.dp))
                    Text(stringResource(R.string.trouble_checking), style = Apple.type.body, color = Apple.colors.secondaryLabel)
                }
            } else {
                TroubleContent(
                    trouble, port,
                    onSearch = { if (keepOpenOnSearch) onSearch() else close(onSearch) },
                    onRepair = onRepair?.let { r -> { close(r) } },
                )
            }
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.ColumnScope.TroubleContent(trouble: Trouble, port: Int, onSearch: () -> Unit, onRepair: (() -> Unit)?) {
    val uriHandler = LocalUriHandler.current
    val context = LocalContext.current
    val bridgeUrl = stringResource(R.string.pairing_bridge_url)
    val look = trouble.look()
    val subtitle = when (trouble) {
        is Trouble.NoNetwork -> stringResource(R.string.trouble_network_body)
        is Trouble.NoBridge -> stringResource(R.string.trouble_bridge_body, port)
        is Trouble.BridgeStopped -> stringResource(R.string.trouble_stopped_body, trouble.ip, port)
        is Trouble.Silent -> stringResource(R.string.trouble_silent_body, trouble.ip, port)
        is Trouble.CiderClosed -> stringResource(R.string.trouble_cider_body, trouble.ip)
        is Trouble.NotHere -> stringResource(R.string.trouble_nothere_body, trouble.ip)
        is Trouble.Rejected -> stringResource(R.string.trouble_rejected_body, trouble.ip)
        is Trouble.Moved -> stringResource(R.string.trouble_moved_body, trouble.ip)
        is Trouble.Working -> stringResource(R.string.trouble_ok_body, trouble.ip)
    }
    val todo = when (trouble) {
        is Trouble.NoNetwork -> listOf(stringResource(R.string.trouble_do_wifi), stringResource(R.string.trouble_do_same_network))
        is Trouble.NoBridge -> listOf(stringResource(R.string.trouble_do_install), stringResource(R.string.trouble_do_same_network), stringResource(R.string.trouble_do_firewall, port))
        is Trouble.BridgeStopped -> listOf(stringResource(R.string.trouble_do_install), stringResource(R.string.trouble_do_restart))
        is Trouble.Silent -> listOf(stringResource(R.string.trouble_do_address, trouble.ip), stringResource(R.string.trouble_do_on), stringResource(R.string.trouble_do_firewall, port))
        is Trouble.CiderClosed -> listOf(stringResource(R.string.trouble_do_open_cider), stringResource(R.string.trouble_do_api), stringResource(R.string.trouble_do_search))
        is Trouble.NotHere -> listOf(stringResource(R.string.trouble_do_same_network), stringResource(R.string.trouble_do_on_cider), stringResource(R.string.trouble_do_firewall, port))
        is Trouble.Rejected -> listOf(stringResource(R.string.trouble_do_repair))
        is Trouble.Moved, is Trouble.Working -> emptyList()
    }
    val steps = when (trouble) {
        is Trouble.NoNetwork -> listOf(Step.Failed, Step.Unknown, Step.Unknown)
        is Trouble.CiderClosed, is Trouble.Rejected -> listOf(Step.Ok, Step.Ok, Step.Failed)
        is Trouble.Moved, is Trouble.Working -> listOf(Step.Ok, Step.Ok, Step.Ok)
        else -> listOf(Step.Ok, Step.Failed, Step.Unknown)
    }
    val labels = listOf(
        stringResource(R.string.trouble_step_network),
        stringResource(R.string.trouble_step_bridge, port),
        stringResource(if (trouble is Trouble.Rejected) R.string.trouble_step_accepted else R.string.trouble_step_cider),
    )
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
            if (todo.isNotEmpty()) {
                Spacer(Modifier.height(28.dp))
                SectionHeader(stringResource(R.string.trouble_todo))
                SettingsGroup {
                    todo.forEachIndexed { i, text ->
                        if (i > 0) SettingsSeparator(start = 52.dp)
                        TodoRow(i + 1, text)
                    }
                }
            }
            if (trouble.vpn && trouble !is Trouble.Working && trouble !is Trouble.Moved) SettingsFooter(stringResource(R.string.trouble_vpn))
            Spacer(Modifier.height(28.dp))
            SettingsGroup {
                when (trouble) {
                    is Trouble.NoNetwork -> {
                        SettingsLink(ConnectionIcons.RowWifi, stringResource(R.string.trouble_wifi_settings)) {
                            val intent = if (android.os.Build.VERSION.SDK_INT >= 29) android.content.Intent(android.provider.Settings.Panel.ACTION_WIFI)
                            else android.content.Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)
                            runCatching { context.startActivity(intent) }
                        }
                        SettingsSeparator()
                    }
                    is Trouble.NoBridge, is Trouble.BridgeStopped, is Trouble.Silent -> {
                        SettingsLink(ConnectionIcons.RowPlug, stringResource(R.string.pairing_bridge_action)) { uriHandler.openUri(bridgeUrl) }
                        SettingsSeparator()
                        // El puente se instala en el PC y quien lo lee está en el teléfono: mandarse el enlace (correo,
                        // mensajería…) en vez de teclear la dirección del README.
                        val shareText = stringResource(R.string.trouble_send_link_text, bridgeUrl)
                        val chooserTitle = stringResource(R.string.trouble_send_link)
                        SettingsLink(MenuIcons.Share, chooserTitle) {
                            val send = android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(android.content.Intent.EXTRA_TEXT, shareText)
                            runCatching { context.startActivity(android.content.Intent.createChooser(send, chooserTitle)) }
                        }
                        SettingsSeparator()
                    }
                    is Trouble.Rejected -> if (onRepair != null) {
                        SettingsLink(ConnectionIcons.RowKey, stringResource(R.string.trouble_repair_action), onRepair)
                        SettingsSeparator()
                    }
                    else -> Unit
                }
                SettingsLink(ConnectionIcons.RowRefresh, stringResource(if (trouble is Trouble.Working || trouble is Trouble.Moved) R.string.trouble_check_again else R.string.pairing_search_again), onSearch)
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
            Step.Ok -> Icons.Rounded.CheckCircle to Green
            Step.Failed -> Icons.Rounded.Cancel to Red
            Step.Unknown -> ConnectionIcons.Unknown to Apple.colors.tertiaryLabel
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
            Text(n.toString(), style = Apple.type.footnote.copy(fontWeight = FontWeight.SemiBold), color = Color.White)
        }
        Text(text, style = Apple.type.body, color = Apple.colors.label)
    }
}
