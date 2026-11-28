package cider.remote.app.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import cider.remote.app.R

/**
 * Icono de la app (el del lanzador: fondo rojo y la nota del primer plano adaptable) en un cuadrado redondeado,
 * como el `AboutIcon` de la versión de iOS (bienvenida 88/20, Acerca de 80/18). El primer plano adaptable mide
 * 108 unidades con lo visible en las 72 del centro: se dibuja a 108/72 del tamaño y se recorta.
 */
@Composable
fun AppIcon(size: Dp, corner: Dp, modifier: Modifier = Modifier) {
    Box(
        modifier.size(size).clip(RoundedCornerShape(corner)).background(colorResource(R.color.ic_launcher_background)),
        contentAlignment = Alignment.Center,
    ) {
        Image(painterResource(R.drawable.ic_launcher_foreground), contentDescription = null, modifier = Modifier.requiredSize(size * 108f / 72f))
    }
}
