package cider.remote.app.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cider.remote.app.R
import cider.remote.app.data.Update
import cider.remote.app.ui.Apple
import cider.remote.app.ui.Appearance
import kotlinx.coroutines.delay

/**
 * Aviso de actualización: una cápsula de vidrio pequeña que baja desde arriba la primera vez que se abre la app
 * con una versión nueva disponible, se queda unos segundos y se va sola (también deslizándola hacia arriba). Tocarla
 * abre el diálogo de actualización. No tapa nada importante ni pide nada: después solo queda el punto del ⋮.
 * [onShown] se llama al aparecer (para no repetirlo con esta versión).
 */
@Composable
fun UpdateBanner(
    update: Update?,
    announced: Boolean,
    backdrop: GlassBackdrop?,
    top: Dp,
    onShown: (Update) -> Unit,
    onOpen: (Update) -> Unit,
    modifier: Modifier = Modifier,
) {
    var visible by remember { mutableStateOf(false) }
    var shown by remember { mutableStateOf<Update?>(null) }
    // Una vez por versión: espera un poco tras abrir la app (que no compita con la carga ni con otros avisos).
    LaunchedEffect(update?.version, announced) {
        if (update == null || announced) return@LaunchedEffect
        delay(1500)
        shown = update
        visible = true
        onShown(update)
        delay(6000)
        visible = false
    }
    val item = shown ?: return
    AnimatedVisibility(
        visible,
        modifier = modifier.padding(top = top),
        enter = slideInVertically(spring(0.8f, 300f)) { -it * 2 } + fadeIn(tween(200)),
        exit = slideOutVertically(tween(250)) { -it * 2 } + fadeOut(tween(200)),
    ) {
        val shape = CircleShape
        val lite = Appearance.lite || backdrop == null
        Row(
            Modifier
                .widthIn(max = 320.dp)
                .shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.25f), spotColor = Color.Black.copy(alpha = 0.2f))
                .clip(shape)
                .then(if (lite) Modifier.background(Apple.colors.bar.copy(alpha = 1f)) else Modifier.glass(backdrop!!, style = GlassStyle.button()).glassEdge(shape))
                .pointerInput(Unit) { detectVerticalDragGestures { _, dy -> if (dy < -6f) visible = false } }
                .combinedClickableCompat(onClick = { visible = false; onOpen(item) })
                .semantics { role = Role.Button; liveRegion = LiveRegionMode.Polite }
                .heightIn(min = 40.dp)
                .padding(start = 12.dp, end = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(Modifier.size(22.dp).clip(CircleShape).background(Apple.colors.accent), contentAlignment = Alignment.Center) {
                Icon(MenuIcons.Update, null, tint = Color.White, modifier = Modifier.size(14.dp))
            }
            Text(
                stringResource(R.string.update_available, item.version),
                style = Apple.type.subhead, color = Apple.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
