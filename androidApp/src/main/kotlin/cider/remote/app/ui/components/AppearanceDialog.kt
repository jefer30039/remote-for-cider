package cider.remote.app.ui.components

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cider.remote.app.R
import cider.remote.app.ui.Appearance
import cider.remote.app.ui.Apple
import cider.remote.app.ui.LookMode
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.shapes.Capsule
import com.kyant.shapes.RoundedRectangle

/**
 * Aviso del modo de la app ([Appearance]). Tarjeta de vidrio de esquinas de 48 dp sobre la página oscurecida (la del
 * diálogo de la demo de Kyant, AndroidLiquidGlass, Apache 2.0). Rediseñada el 2026-12-02 (pedido del usuario: "que se
 * vea limpio igual que la pantalla de conexión, pero manteniendo un diálogo"): icono en círculo, título y una frase;
 * las dos opciones como filas de una lista agrupada (icono, nombre, "Sugerido" en la del dispositivo y ✓ en la
 * elegida; tocar una la prueba **en vivo**, la propia tarjeta deja de ser de vidrio en rendimiento); debajo, dónde
 * cambiarlo y un solo botón. La primera vez (tras emparejar o al actualizar) sale sola; desde ⋮ › Rendimiento es el
 * mismo, y salir sin aceptar deja el modo que había.
 */
@Composable
fun AppearanceDialog(backdrop: Backdrop?) {
    val context = LocalContext.current
    val firstRun = remember { !Appearance.chosen }
    val before = remember { Appearance.mode }
    val mode = Appearance.mode
    val lite = mode == LookMode.Performance
    val dark = Apple.colors.isDark
    val content = if (dark) Color.White else Color.Black
    val accent = Apple.colors.accent
    val container = if (dark) Color(0xFF121212).copy(0.4f) else Color(0xFFFAFAFA).copy(0.6f)
    val dim = if (dark) Color(0xFF121212).copy(0.56f) else Color(0xFF29293A).copy(0.23f)
    val accept = { Appearance.choose(context, mode) }
    // La primera vez, salir es quedarse con el modo que se ve; desde el menú, volver al que había.
    val dismiss = { if (firstRun) accept() else { Appearance.preview(before); Appearance.chooserOpen = false } }
    BackHandler { dismiss() }
    val shape = RoundedCornerShape(48.dp)
    // El texto secundario se suma a lo de detrás en oscuro con vidrio, como en la demo ("plus lighter").
    val plus = Modifier.then(if (dark && !lite && backdrop != null) Modifier.graphicsLayer(blendMode = BlendMode.Plus) else Modifier)
    Box(
        Modifier.fillMaxSize().background(dim).pointerInput(Unit) { detectTapGestures { dismiss() } },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.widthIn(max = 420.dp).padding(28.dp)
                .then(
                    // Lisa y opaca: sin desenfoque, lo de detrás se leía a través de la tarjeta.
                    if (lite || backdrop == null) Modifier.shadow(16.dp, shape, ambientColor = Color.Black.copy(alpha = 0.3f))
                        .clip(shape).background(if (dark) Color(0xFF1C1C1E) else Color(0xFFF9F9F9))
                    else Modifier.drawBackdrop(
                        backdrop = backdrop,
                        shape = { RoundedRectangle(48.dp) },
                        effects = {
                            vibrancy()
                            blur(if (dark) 8.dp.toPx() else 16.dp.toPx())
                            lens(24.dp.toPx(), 48.dp.toPx(), depthEffect = true)
                        },
                        highlight = { Highlight.Plain },
                        onDrawSurface = { drawRect(container) },
                    ),
                )
                .fillMaxWidth()
                // Los toques dentro de la tarjeta no la cierran.
                .pointerInput(Unit) { detectTapGestures { } }
                .padding(horizontal = 22.dp, vertical = 26.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.size(60.dp).clip(CircleShape).background(accent.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
                Icon(if (lite) ConnectionIcons.LookPerformance else ConnectionIcons.LookFull, null, tint = accent, modifier = Modifier.size(30.dp))
            }
            Spacer(Modifier.height(14.dp))
            BasicText(
                stringResource(if (lite) R.string.look_performance_on else R.string.look_full_on),
                style = Apple.type.body.copy(color = content, fontSize = 21.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center),
            )
            Spacer(Modifier.height(6.dp))
            BasicText(
                stringResource(if (lite) R.string.look_performance_short else R.string.look_full_short), plus,
                style = Apple.type.body.copy(color = content.copy(alpha = 0.68f), fontSize = 15.sp, lineHeight = 20.sp, textAlign = TextAlign.Center),
            )
            Spacer(Modifier.height(20.dp))
            // Lista agrupada con las dos opciones.
            val group = if (lite || backdrop == null) (if (dark) Color(0xFF2C2C2E) else Color.White) else content.copy(alpha = 0.07f)
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(group)) {
                LookOption(ConnectionIcons.RowLookFull, stringResource(R.string.look_option_full), LookMode.Full, mode, content, accent)
                Box(Modifier.padding(start = 54.dp).fillMaxWidth().height(0.5.dp).background(content.copy(alpha = 0.12f)))
                LookOption(ConnectionIcons.RowLookPerformance, stringResource(R.string.look_option_performance), LookMode.Performance, mode, content, accent)
            }
            Spacer(Modifier.height(8.dp))
            // Pie como el de las listas agrupadas de iOS: por qué se sugiere ese modo (los datos que mira Appearance.suggest)
            // y dónde cambiarlo. Pedido por el usuario: "sugerido según las características de tu dispositivo".
            BasicText(
                lookFootnote(), plus.fillMaxWidth().padding(horizontal = 16.dp),
                style = Apple.type.footnote.copy(color = content.copy(alpha = 0.55f)),
            )
            Spacer(Modifier.height(20.dp))
            Row(Modifier.fillMaxWidth()) {
                DialogCapsule(stringResource(R.string.look_accept), Color.White, accent) { accept() }
            }
        }
    }
}

/** "Sugerido según tu dispositivo: Android 16, 12 GB de RAM y procesador de 3,2 GHz. Puedes cambiarlo…" (lo que se sepa). */
@Composable
private fun lookFootnote(): String {
    val parts = buildList {
        Appearance.androidVersion.takeIf { it.isNotBlank() }?.let { add(stringResource(R.string.look_spec_android, it)) }
        Appearance.ramGb.takeIf { it > 0 }?.let { add(stringResource(R.string.look_spec_ram, it)) }
        Appearance.cpuGhz.takeIf { it > 0 }?.let { add(stringResource(R.string.look_spec_cpu, String.format(java.util.Locale.getDefault(), "%.1f", it))) }
    }
    val and = stringResource(R.string.look_spec_and)
    val list = when (parts.size) {
        0 -> null
        1 -> parts[0]
        else -> parts.dropLast(1).joinToString(", ") + and + parts.last()
    }
    val why = list?.let { stringResource(R.string.look_suggested_by, it) } ?: stringResource(R.string.look_suggested_this)
    return why + " " + stringResource(R.string.look_change_later)
}

/** Fila de una opción: icono, nombre, "Sugerido" si es la del dispositivo y ✓ si es la elegida. Tocarla la prueba en vivo. */
@Composable
private fun LookOption(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, option: LookMode, current: LookMode, content: Color, accent: Color) {
    val selected = option == current
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .combinedClickableCompat(onClick = { Appearance.preview(option) })
            .semantics { role = Role.RadioButton; this.selected = selected }
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Icon(icon, null, tint = if (selected) accent else content.copy(alpha = 0.6f), modifier = Modifier.size(24.dp))
        // Nombre y "Sugerido" juntos ocupan lo que queda (con un Spacer de peso aparte, el nombre se cortaba a la mitad).
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            BasicText(label, style = Apple.type.body.copy(color = content, fontSize = 16.sp), maxLines = 1)
            if (option == Appearance.suggested) BasicText(
                stringResource(R.string.look_suggested_tag),
                Modifier.clip(CircleShape).background(accent.copy(alpha = 0.14f)).padding(horizontal = 8.dp, vertical = 3.dp),
                style = Apple.type.caption.copy(color = accent, fontWeight = FontWeight.Medium), maxLines = 1,
            )
        }
        if (selected) Icon(ConnectionIcons.Check, null, tint = accent, modifier = Modifier.size(20.dp))
    }
}

@Composable
internal fun RowScope.DialogCapsule(label: String, color: Color, background: Color, onClick: () -> Unit) {
    Row(
        Modifier.clip(Capsule()).background(background)
            .combinedClickableCompat(onClick = onClick)
            .semantics { role = Role.Button }
            .height(48.dp).weight(1f).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicText(label, style = Apple.type.body.copy(color = color, fontSize = 16.sp), maxLines = 1)
    }
}

/**
 * Tarjeta de vidrio de los diálogos (la del aviso de modo, sacada para reutilizarla): oscurecido que cierra al
 * tocarlo, tarjeta de 48 dp de vidrio de Kyant o, sin [backdrop] (modo rendimiento), lisa y opaca; título, texto y
 * dos cápsulas: [secondary] neutra y [primary] con su color de fondo y texto blanco.
 */
@Composable
internal fun GlassDialogCard(
    backdrop: Backdrop?,
    dark: Boolean,
    container: Color,
    dim: Color,
    onDismiss: () -> Unit,
    title: String,
    text: String,
    content: Color,
    secondary: Pair<String, () -> Unit>,
    primary: Triple<String, Color, () -> Unit>,
    /** Tercera opción, discreta: texto en el acento debajo de los botones. */
    extra: Pair<String, () -> Unit>? = null,
) {
    val shape = RoundedCornerShape(48.dp)
    Box(
        Modifier.fillMaxSize().background(dim).pointerInput(Unit) { detectTapGestures { onDismiss() } },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.widthIn(max = 480.dp).padding(40.dp)
                .then(
                    if (backdrop == null) Modifier.shadow(16.dp, shape, ambientColor = Color.Black.copy(alpha = 0.3f))
                        .clip(shape).background(if (dark) Color(0xFF1C1C1E) else Color(0xFFF9F9F9))
                    else Modifier.drawBackdrop(
                        backdrop = backdrop,
                        shape = { RoundedRectangle(48.dp) },
                        effects = {
                            vibrancy()
                            blur(if (dark) 8.dp.toPx() else 16.dp.toPx())
                            lens(24.dp.toPx(), 48.dp.toPx(), depthEffect = true)
                        },
                        highlight = { Highlight.Plain },
                        onDrawSurface = { drawRect(container) },
                    ),
                )
                .fillMaxWidth()
                .pointerInput(Unit) { detectTapGestures { } },
        ) {
            BasicText(
                title, Modifier.padding(28.dp, 24.dp, 28.dp, 12.dp),
                style = Apple.type.body.copy(color = content, fontSize = 24.sp, lineHeight = 29.sp, fontWeight = FontWeight.Medium),
            )
            BasicText(
                text,
                Modifier.then(if (dark && backdrop != null) Modifier.graphicsLayer(blendMode = BlendMode.Plus) else Modifier)
                    .padding(28.dp, 0.dp, 28.dp, 12.dp),
                style = Apple.type.body.copy(color = content.copy(alpha = 0.68f), fontSize = 15.sp, lineHeight = 20.sp),
            )
            Row(
                Modifier.padding(24.dp, 12.dp, 24.dp, if (extra != null) 8.dp else 24.dp).fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                DialogCapsule(secondary.first, content, if (backdrop == null) content.copy(alpha = 0.08f) else container.copy(alpha = 0.2f), secondary.second)
                DialogCapsule(primary.first, Color.White, primary.second, primary.third)
            }
            if (extra != null) BasicText(
                extra.first,
                Modifier.align(Alignment.CenterHorizontally).padding(bottom = 16.dp).clip(RoundedCornerShape(8.dp))
                    .pointerInput(Unit) { detectTapGestures { extra.second() } }.padding(horizontal = 12.dp, vertical = 8.dp),
                style = Apple.type.body.copy(color = Apple.colors.accentText, fontSize = 15.sp),
            )
        }
    }
}
