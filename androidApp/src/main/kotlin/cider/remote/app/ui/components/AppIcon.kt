package cider.remote.app.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import cider.remote.app.R

/**
 * Icono de la app tal como lo pinta iOS 26+ con su vidrio (render de `ictool` sobre el `.icon` de la versión de iOS,
 * `drawable(-night)-nodpi/app_icon_glass.webp`, claro u oscuro según el tema; ya trae la máscara de iOS), con una
 * sombra suave detrás. Como el `AboutIcon` de iOS: bienvenida 88/20, Acerca de 80/18 ([corner] da la sombra).
 */
@Composable
fun AppIcon(size: Dp, corner: Dp, modifier: Modifier = Modifier) {
    Image(
        painterResource(R.drawable.app_icon_glass), contentDescription = null,
        modifier = modifier.size(size)
            // Sombra suave por detrás, como los iconos de iOS en la bienvenida y "Acerca de" (pedido del usuario).
            .drawBehind {
                val r = corner.toPx()
                drawIntoCanvas { c ->
                    c.nativeCanvas.drawRoundRect(0f, 5.dp.toPx(), this.size.width, this.size.height + 5.dp.toPx(), r, r, IconShadow.paint(14.dp.toPx()))
                }
            },
    )
}

private object IconShadow {
    private var cached: Pair<Int, android.graphics.Paint>? = null
    fun paint(blur: Float): android.graphics.Paint {
        cached?.let { if (it.first == blur.toInt()) return it.second }
        return android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.argb(56, 0, 0, 0)
            maskFilter = android.graphics.BlurMaskFilter(blur, android.graphics.BlurMaskFilter.Blur.NORMAL)
        }.also { cached = blur.toInt() to it }
    }
}
