package cider.remote.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Feedback
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import cider.remote.app.R
import cider.remote.app.data.Update
import cider.remote.app.data.UpdateChecker
import cider.remote.app.data.UpdateStatus
import cider.remote.app.ui.Apple
import kotlinx.coroutines.launch

/**
 * "Acerca de" como hoja, copiada de la versión de iOS (`AboutView` en LibraryView.swift, capturas del
 * simulador de iOS 27 del 2026-11-28): título centrado con "Listo", icono de 80 dp, nombre, "Versión X (n)",
 * lista con el código en GitHub e "Informar de un problema", y el aviso de marcas debajo. Android añade la
 * sección de actualizaciones (en iOS no hay: allí se instala con SideStore).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AboutSheet(updates: UpdateChecker, status: UpdateStatus, onDismiss: () -> Unit, onUpdate: (Update) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun close() { scope.launch { state.hide() }.invokeOnCompletion { onDismiss() } }
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = state,
        // Como la hoja de iOS: empieza 10 dp por debajo de la barra de estado (sin esto, en tablet subía hasta
        // tocarla).
        modifier = Modifier.windowInsetsPadding(WindowInsets.statusBars).padding(top = 10.dp),
        // En oscuro, gris elevado como la hoja de iOS (#1C1C1E, tarjetas #2C2C2E): en negro no se distinguía de
        // lo de detrás.
        containerColor = if (Apple.colors.isDark) SheetDark else Apple.colors.groupedBackground,
        shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
        dragHandle = null,
    ) {
        AboutContent(updates, status, onDone = ::close, onUpdate = onUpdate)
    }
}

@Composable
private fun AboutContent(updates: UpdateChecker, status: UpdateStatus, onDone: () -> Unit, onUpdate: (Update) -> Unit) {
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    var checking by remember { mutableStateOf(false) }
    // null = sin resultado todavía; true/false = resultado de "Comprobar ahora"
    var checked by remember { mutableStateOf<Boolean?>(null) }
    var showNews by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize()) {
        // Cabecera: título centrado y "Listo" en cápsula a la derecha.
        Box(Modifier.fillMaxWidth().height(64.dp).padding(horizontal = 16.dp)) {
            Text(
                stringResource(R.string.about_title), style = Apple.type.headline, color = Apple.colors.label,
                modifier = Modifier.align(Alignment.Center),
            )
            Text(
                stringResource(R.string.action_done), style = Apple.type.body.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium),
                color = Apple.colors.accentText,
                modifier = Modifier.align(Alignment.CenterEnd).clip(CircleShape)
                    .background(if (Apple.colors.isDark) CardDark else Color.White)
                    .border(0.5.dp, Apple.colors.circleBorder, CircleShape)
                    .combinedClickableCompat(onClick = onDone)
                    .semantics { role = Role.Button }
                    .padding(horizontal = 16.dp, vertical = 9.dp),
            )
        }
        Column(
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).navigationBarsPadding()
                .padding(horizontal = 20.dp).padding(bottom = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(40.dp))
            AppIcon(80.dp, 18.dp)
            Spacer(Modifier.height(12.dp))
            Text("Remote for Cider", style = Apple.type.title2, color = Apple.colors.label)
            Spacer(Modifier.height(6.dp))
            // "Versión X ›" abre las novedades de esta versión (si tiene), como pidió el usuario.
            val news = remember { WhatsNew.latest(updates.installedVersion) }
            Row(
                Modifier.clip(CircleShape)
                    .then(if (news.isNotEmpty()) Modifier.combinedClickableCompat(onClick = { showNews = true }).semantics { role = Role.Button } else Modifier)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(R.string.about_version_build, updates.installedVersion), style = Apple.type.body, color = Apple.colors.secondaryLabel)
                if (news.isNotEmpty()) {
                    Icon(
                        Icons.Rounded.ChevronRight, stringResource(R.string.news_title), tint = Apple.colors.secondaryLabel,
                        modifier = Modifier.padding(start = 2.dp).size(20.dp),
                    )
                }
            }
            if (showNews) WhatsNewSheet(news, updates.installedVersion) { showNews = false }
            Spacer(Modifier.height(36.dp))

            Column(Modifier.widthIn(max = 560.dp)) {
                SettingsGroup {
                    SettingsLink(Icons.Rounded.Code, stringResource(R.string.about_source_code)) { uriHandler.openUri(UpdateChecker.REPO_URL) }
                    SettingsSeparator()
                    SettingsLink(Icons.Outlined.Feedback, stringResource(R.string.about_report)) { uriHandler.openUri(UpdateChecker.REPO_URL + "/issues") }
                }
                SettingsFooter(stringResource(R.string.about_legal))

                Spacer(Modifier.height(28.dp))
                SettingsGroup {
                    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.update_toggle), style = Apple.type.body, color = Apple.colors.label, modifier = Modifier.weight(1f))
                        cider.remote.app.ui.liquid.LiquidToggle(checked = status.enabled, onCheckedChange = { scope.launch { updates.setEnabled(it) } })
                    }
                    if (status.enabled) {
                        SettingsSeparator(start = 16.dp)
                        val update = status.update
                        val (text, action) = when {
                            update != null -> stringResource(R.string.update_download, update.version) to { onUpdate(update) }
                            checked == false -> stringResource(R.string.update_check_failed) to null
                            checked == true -> stringResource(R.string.update_up_to_date) to null
                            else -> stringResource(R.string.update_check_now) to {
                                if (!checking) {
                                    checking = true
                                    scope.launch { checked = updates.checkNow(); checking = false }
                                }
                            }
                        }
                        Text(
                            text, style = Apple.type.body,
                            color = if (action != null && !checking) Apple.colors.accentText else Apple.colors.secondaryLabel,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)
                                .then(if (action != null) Modifier.combinedClickableCompat(onClick = action) else Modifier)
                                .padding(horizontal = 16.dp, vertical = 15.dp),
                        )
                    }
                }
                SettingsFooter(stringResource(R.string.update_toggle_hint))
            }
        }
    }
}

/** Sección agrupada de iOS: tarjeta blanca (gris en oscuro) de esquinas grandes. */
@Composable
internal fun SettingsGroup(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(26.dp))
            .background(if (Apple.colors.isDark) CardDark else Color.White),
        content = content,
    )
}

@Composable
internal fun SettingsLink(icon: ImageVector, text: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).combinedClickableCompat(onClick = onClick)
            .semantics { role = Role.Button }.padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, null, tint = Apple.colors.accentText, modifier = Modifier.size(24.dp))
        Text(text, style = Apple.type.body, color = Apple.colors.accentText)
    }
}

/** Separador con sangría hasta el texto (como en las listas de iOS). */
@Composable
internal fun SettingsSeparator(start: androidx.compose.ui.unit.Dp = 56.dp) {
    Box(Modifier.padding(start = start, end = 16.dp).fillMaxWidth().height(0.5.dp).background(Apple.colors.separator))
}

@Composable
internal fun SettingsFooter(text: String) {
    Text(
        text, style = Apple.type.footnote, color = Apple.colors.secondaryLabel, textAlign = TextAlign.Start,
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
    )
}

internal val SheetDark = Color(0xFF1C1C1E)
internal val CardDark = Color(0xFF2C2C2E)
