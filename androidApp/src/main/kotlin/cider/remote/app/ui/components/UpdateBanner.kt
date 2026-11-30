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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.draw.drawBehind
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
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
 * Aviso de actualización, con el formato del aviso de los AirPods de iOS: cápsula de vidrio pegada a la barra de
 * estado, con el icono a la izquierda y dos líneas centradas ("Actualización disponible" / "Versión X"), sobre una
 * sombra amplia y muy difuminada. Baja la primera vez que se abre la app con una versión nueva, está como mucho 6 s y
 * se va sola (también deslizándola hacia arriba); tocarla abre el diálogo de actualización. [onShown] se llama al
 * aparecer (no se repite con esta versión) y [onVisible] dice si está en pantalla (el punto del ⋮ sale al irse).
 */
@Composable
fun UpdateBanner(
    update: Update?,
    announced: Boolean,
    backdrop: GlassBackdrop?,
    top: Dp,
    onShown: (Update) -> Unit,
    onOpen: (Update) -> Unit,
    onVisible: (Boolean) -> Unit = {},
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
    }
    // Como mucho 6 s en pantalla contando la entrada (~0,4 s): a los 5,6 s empieza a irse. En un efecto aparte:
    // `onShown` marca la versión como anunciada, eso cambia `announced` y reiniciaba el efecto de arriba, que
    // cancelaba esta espera y la cápsula se quedaba para siempre.
    LaunchedEffect(shown?.version) {
        if (shown == null) return@LaunchedEffect
        delay(5600)
        visible = false
    }
    val showing by rememberUpdatedState(onVisible)
    LaunchedEffect(visible) { showing(visible) }
    val item = shown ?: return
    AnimatedVisibility(
        visible,
        modifier = modifier.padding(top = top),
        enter = slideInVertically(spring(0.8f, 300f)) { -it * 2 } + fadeIn(tween(200)),
        exit = slideOutVertically(tween(250)) { -it * 2 } + fadeOut(tween(200)),
    ) {
        val shape = CircleShape
        val lite = Appearance.lite || backdrop == null
        Box(
            Modifier
                // Sombra amplia y suave detrás (el vidrio es opaco: solo se ve por fuera).
                .drawBehind {
                    val r = size.height / 2
                    drawIntoCanvas { c ->
                        c.nativeCanvas.drawRoundRect(0f, 6.dp.toPx(), size.width, size.height + 6.dp.toPx(), r, r, BannerShadow.paint(22.dp.toPx()))
                    }
                }
                .widthIn(min = 236.dp, max = 340.dp)
                .clip(shape)
                .then(if (lite) Modifier.background(Apple.colors.bar.copy(alpha = 1f)) else Modifier.glass(backdrop!!, style = GlassStyle.button()).glassEdge(shape))
                .pointerInput(Unit) { detectVerticalDragGestures { _, dy -> if (dy < -6f) visible = false } }
                .combinedClickableCompat(onClick = { visible = false; onOpen(item) })
                .semantics { role = Role.Button; liveRegion = LiveRegionMode.Polite }
                .heightIn(min = 54.dp)
                .padding(start = 18.dp, end = 26.dp, top = 7.dp, bottom = 7.dp),
            contentAlignment = Alignment.Center,
        ) {
            // Bandeja con flecha hacia abajo, en el azul de acento y sin círculo (pedido del usuario).
            Icon(MenuIcons.Update, null, tint = Apple.colors.accent, modifier = Modifier.align(Alignment.CenterStart).size(26.dp))
            Column(Modifier.padding(start = 34.dp, end = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    stringResource(R.string.update_banner_title), style = Apple.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                    color = Apple.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Text(
                    stringResource(R.string.update_banner_version, item.version), style = Apple.type.subhead,
                    color = Apple.colors.secondaryLabel, maxLines = 1,
                )
            }
        }
    }
}

private object BannerShadow {
    private val paints = HashMap<Int, android.graphics.Paint>()
    fun paint(blur: Float) = paints.getOrPut(blur.toInt()) {
        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.argb(46, 0, 0, 0)
            maskFilter = android.graphics.BlurMaskFilter(blur, android.graphics.BlurMaskFilter.Blur.NORMAL)
        }
    }
}
