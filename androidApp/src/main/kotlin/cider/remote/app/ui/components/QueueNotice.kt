package cider.remote.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cider.remote.app.R
import cider.remote.app.ui.Appearance
import cider.remote.app.ui.Apple
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.shadow.Shadow
import androidx.compose.ui.unit.DpOffset
import com.kyant.shapes.RoundedRectangle
import kotlinx.coroutines.delay

/**
 * Aviso tras «Reproducir a continuación» / «Reproducir al final» (Apple Music en iOS 27, captura del usuario del
 * 2026-12-05): una pieza pequeña centrada sobre el miniplayer con el icono de la cola y el texto, que se va sola.
 * No es de vidrio: es el material esmerilado oscuro de siempre de iOS (pedido expreso del usuario).
 * Medido en la captura (iPhone, 2 px/pt): 155,5 × 53,5 pt, esquinas ~15, color (38, 39, 43) sobre (13, 20, 28) y
 * el texto de la lista de detrás casi no se ve; 26,5 pt entre su borde inferior y el del miniplayer.
 */
object QueueNotice {
    enum class Kind { Next, Last }

    internal var kind by mutableStateOf<Kind?>(null)
        private set
    internal var serial by mutableIntStateOf(0)
        private set

    fun show(kind: Kind) {
        this.kind = kind
        serial++
    }
}

/** Gris del material medido en la captura: (42, 42, 46) al 85 % da (38, 39, 43) sobre el fondo de la lista. */
private val NoticeTint = Color(0xFF2A2A2E).copy(alpha = 0.85f)
private val NoticeSolid = Color(0xFF26272B)
private val NoticeShape = RoundedCornerShape(15.dp)

/** Separación entre el aviso y lo de abajo (miniplayer), como en la captura. */
val QueueNoticeGap = 26.dp

@Composable
fun QueueNoticeHost(backdrop: Backdrop, modifier: Modifier = Modifier) {
    val kind = QueueNotice.kind ?: return
    val serial = QueueNotice.serial
    val shown = remember { Animatable(0f) }
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(serial) {
        visible = true
        // Entra rápido (escala 0,92 → 1 y fundido), se queda un momento y sale fundiéndose.
        shown.animateTo(1f, tween(220))
        delay(1800)
        shown.animateTo(0f, tween(260))
        visible = false
    }
    if (!visible && shown.value == 0f) return
    val lite = Appearance.lite
    val text = stringResource(if (kind == QueueNotice.Kind.Next) R.string.queue_notice_next else R.string.queue_notice_last)
    Box(
        modifier
            .graphicsLayer {
                val v = shown.value
                alpha = v
                val s = 0.92f + 0.08f * v
                scaleX = s; scaleY = s
            }
            .then(
                if (lite) Modifier.shadow(16.dp, NoticeShape, ambientColor = Color.Black.copy(alpha = 0.3f), spotColor = Color.Black.copy(alpha = 0.3f))
                    .clip(NoticeShape).background(NoticeSolid)
                else Modifier.drawBackdrop(
                    backdrop = backdrop,
                    shape = { RoundedRectangle(15.dp) },
                    effects = { blur(20f.dp.toPx()) },
                    // Sin el brillo del borde del vidrio (salía una línea clara que el material de iOS no tiene).
                    highlight = null,
                    shadow = { Shadow(radius = 16.dp, offset = DpOffset(0.dp, 4.dp), color = Color.Black.copy(alpha = 0.25f)) },
                    onDrawSurface = { drawRect(NoticeTint) },
                ),
            )
            .height(53.dp)
            .semantics { liveRegion = LiveRegionMode.Polite },
        contentAlignment = Alignment.Center,
    ) {
        Row(Modifier.padding(start = 16.dp, end = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            TintedIcon(if (kind == QueueNotice.Kind.Next) cider.remote.app.ui.AppleIcons.PlayNext else cider.remote.app.ui.AppleIcons.PlayLast, 24.dp, { Color.White })
            Spacer(Modifier.width(11.dp))
            BasicText(
                text,
                style = Apple.type.callout.merge(TextStyle(color = Color.White.copy(alpha = 0.95f), fontWeight = FontWeight.SemiBold, fontSize = 16.sp)),
                maxLines = 1,
            )
        }
    }
}
