/*
 * Copyright (c) Kyant
 * Licensed under the Apache License, Version 2.0 (http://www.apache.org/licenses/LICENSE-2.0).
 * Tomado de AndroidLiquidGlass (https://github.com/Kyant0/AndroidLiquidGlass), app de ejemplo "Catalog".
 * Modificado para Remote for Cider.
 */
package cider.remote.app.ui.liquid

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.spring
import cider.remote.app.ui.Apple
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.foundation.border
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.fastCoerceIn
import androidx.compose.ui.util.fastRoundToInt
import androidx.compose.ui.util.lerp
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberCombinedBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.shadow.InnerShadow
import com.kyant.backdrop.shadow.Shadow
import com.kyant.shapes.Capsule
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.sign

@Composable
fun LiquidBottomTabs(
    selectedTabIndex: () -> Int,
    onTabSelected: (index: Int) -> Unit,
    backdrop: Backdrop,
    tabsCount: Int,
    modifier: Modifier = Modifier,
    /** 0 = barra completa, 1 = pastilla minimizada (iOS 26); se lee al dibujar, no en composición. */
    compactProgress: () -> Float = { 0f },
    /** Velo del contenedor, leído al dibujar (se adapta a lo que hay detrás); por defecto, el del tema. */
    containerColor: (() -> Color)? = null,
    /** Encima de todo, del tamaño de la barra (el icono de la pastilla minimizada). */
    overlay: @Composable BoxScope.() -> Unit = {},
    /** Toque sin arrastre sobre la lente (la pestaña activa): la lente se traga el clic de la pestaña de debajo. */
    onCurrentTabTapped: () -> Unit = {},
    /** Alto de la barra y de la lente (teléfono: 64 y 56 dp; la barra superior de tablet es más baja). */
    barHeight: androidx.compose.ui.unit.Dp = 64f.dp,
    lensHeight: androidx.compose.ui.unit.Dp = 56f.dp,
    /**
     * Peso de cada pestaña (las mismas que reciban [LiquidBottomTab] con su `weight`): segmentos de distinto
     * ancho, como la barra superior del iPad (cada pestaña del ancho de su texto). La lente pasa de una a otra
     * cambiando de ancho. Null = todas iguales (lo del ejemplo de Kyant).
     */
    tabWeights: List<Float>? = null,
    content: @Composable RowScope.() -> Unit
) {
    // Colores de la app en vez de los fijos del ejemplo.
    val isLightTheme = !Apple.colors.isDark
    val accentColor = Apple.colors.accent
    val themeContainer = if (isLightTheme) Color(0xFFFAFAFA).copy(0.4f) else Color(0xFF121212).copy(0.4f)
    val containerColor: () -> Color = containerColor ?: { themeContainer }

    val tabsBackdrop = rememberLayerBackdrop()
    // Modo rendimiento (Appearance): cápsula lisa del tema y lente sin refracción ni desenfoque; la lente
    // sigue leyendo la copia teñida de las pestañas para que la activa salga en el acento.
    val lite = cider.remote.app.ui.Appearance.lite
    val flat = cider.remote.app.ui.Apple.colors.bar

    // Ancho medido en un estado, no BoxWithConstraints: al minimizar la barra (iOS 26) el ancho
    // cambia en cada fotograma y BoxWithConstraints recomponía toda la barra (22 ms por fotograma).
    // Solo se lee en lambdas de arrastre y dibujo.
    var widthPx by remember { mutableFloatStateOf(0f) }
    Box(
        modifier.onSizeChanged { widthPx = it.width.toFloat() },
        contentAlignment = Alignment.CenterStart
    ) {
        val density = LocalDensity.current
        val weights = tabWeights ?: List(tabsCount) { 1f }
        val starts = remember(weights) { weights.runningFold(0f) { a, w -> a + w } }
        val inner: () -> Float = { with(density) { (widthPx - 8f.dp.toPx()) / starts.last() } }
        // Posición e ancho de la lente para un valor continuo (2,4 = 40 % del camino de la 3.ª a la 4.ª).
        fun at(value: Float, of: (Int) -> Float): Float {
            val i = value.toInt().fastCoerceIn(0, tabsCount - 1)
            val j = (i + 1).fastCoerceIn(0, tabsCount - 1)
            return lerp(of(i), of(j), (value - i).fastCoerceIn(0f, 1f))
        }
        val lensStart: (Float) -> Float = { v -> at(v) { starts[it] } * inner() }
        val lensWidth: (Float) -> Float = { v -> at(v) { weights[it] } * inner() }
        // Valor de la lente (se conecta abajo, al crear la animación): el ancho del tramo en que está.
        var dragValue: () -> Float = { selectedTabIndex().toFloat() }
        val tabWidth: () -> Float = { lensWidth(dragValue()) }

        val offsetAnimation = remember { Animatable(0f) }
        val panelOffset by remember(density) {
            derivedStateOf {
                val fraction = (offsetAnimation.value / widthPx.coerceAtLeast(1f)).fastCoerceIn(-1f, 1f)
                with(density) {
                    4f.dp.toPx() * fraction.sign * EaseOut.transform(abs(fraction))
                }
            }
        }

        val isLtr = LocalLayoutDirection.current == LayoutDirection.Ltr
        val animationScope = rememberCoroutineScope()
        var currentIndex by remember(selectedTabIndex) {
            mutableIntStateOf(selectedTabIndex())
        }
        var dragged = false
        val tapped by rememberUpdatedState(onCurrentTabTapped)
        val dampedDragAnimation = remember(animationScope) {
            DampedDragAnimation(
                animationScope = animationScope,
                initialValue = selectedTabIndex().toFloat(),
                valueRange = 0f..(tabsCount - 1).toFloat(),
                visibilityThreshold = 0.001f,
                initialScale = 1f,
                pressedScale = 78f / 56f,
                onDragStarted = { dragged = false },
                onDragStopped = {
                    val targetIndex = targetValue.fastRoundToInt().fastCoerceIn(0, tabsCount - 1)
                    if (!dragged && targetIndex == currentIndex) tapped()
                    currentIndex = targetIndex
                    animateToValue(targetIndex.toFloat())
                    animationScope.launch {
                        offsetAnimation.animateTo(
                            0f,
                            spring(1f, 300f, 0.5f)
                        )
                    }
                },
                onDrag = { _, dragAmount ->
                    // El inspector llama aquí con desplazamiento cero nada más tocar: solo cuenta el movimiento real.
                    if (dragAmount != Offset.Zero) dragged = true
                    updateValue(
                        (targetValue + dragAmount.x / tabWidth() * if (isLtr) 1f else -1f)
                            .fastCoerceIn(0f, (tabsCount - 1).toFloat())
                    )
                    animationScope.launch {
                        offsetAnimation.snapTo(offsetAnimation.value + dragAmount.x)
                    }
                }
            )
        }
        dragValue = { dampedDragAnimation.value }
        LaunchedEffect(selectedTabIndex) {
            snapshotFlow { selectedTabIndex() }
                .collectLatest { index ->
                    currentIndex = index
                }
        }
        LaunchedEffect(dampedDragAnimation) {
            snapshotFlow { currentIndex }
                .drop(1)
                .collectLatest { index ->
                    dampedDragAnimation.animateToValue(index.toFloat())
                    onTabSelected(index)
                }
        }

        val interactiveHighlight = remember(animationScope) {
            InteractiveHighlight(
                animationScope = animationScope,
                position = { size, offset ->
                    Offset(
                        if (isLtr) lensStart(dampedDragAnimation.value) + lensWidth(dampedDragAnimation.value) / 2f + panelOffset
                        else size.width - lensStart(dampedDragAnimation.value) - lensWidth(dampedDragAnimation.value) / 2f + panelOffset,
                        size.height / 2f
                    )
                }
            )
        }

        Row(
            Modifier
                .graphicsLayer {
                    translationX = panelOffset
                }
                .then(if (lite) Modifier.shadow(12f.dp, Capsule(), ambientColor = Color.Black.copy(alpha = 0.4f))
                    .clip(Capsule()).drawBehind { drawRect(flat) }.border(0.5f.dp, cider.remote.app.ui.Apple.colors.circleBorder, Capsule())
                else Modifier.drawBackdrop(
                    backdrop = backdrop,
                    shape = { Capsule() },
                    effects = {
                        vibrancy()
                        blur(8f.dp.toPx())
                        lens(24f.dp.toPx(), 24f.dp.toPx())
                    },
                    layerBlock = {
                        val progress = dampedDragAnimation.pressProgress
                        val scale = lerp(1f, 1f + 16f.dp.toPx() / size.width, progress)
                        scaleX = scale
                        scaleY = scale
                    },
                    onDrawSurface = { drawRect(containerColor()) }
                ))
                .then(interactiveHighlight.modifier)
                .compactHeight(barHeight, compactProgress)
                .fillMaxWidth()
                .padding(4f.dp),
            verticalAlignment = Alignment.CenterVertically,
            content = content
        )

        CompositionLocalProvider(
            LocalLiquidBottomTabScale provides {
                lerp(1f, 1.2f, dampedDragAnimation.pressProgress)
            }
        ) {
            Row(
                Modifier
                    .clearAndSetSemantics {}
                    .alpha(0f)
                    .layerBackdrop(tabsBackdrop)
                    .graphicsLayer {
                        translationX = panelOffset
                    }
                    .then(if (lite) Modifier.drawBehind { drawRect(flat) } else Modifier.drawBackdrop(
                        backdrop = backdrop,
                        shape = { Capsule() },
                        effects = {
                            val progress = dampedDragAnimation.pressProgress
                            vibrancy()
                            blur(8f.dp.toPx())
                            lens(
                                24f.dp.toPx() * progress,
                                24f.dp.toPx() * progress
                            )
                        },
                        highlight = {
                            val progress = dampedDragAnimation.pressProgress
                            Highlight.Default.copy(alpha = progress)
                        },
                        onDrawSurface = { drawRect(containerColor()) }
                    ))
                    .then(interactiveHighlight.modifier)
                    .compactHeight(lensHeight, compactProgress)
                    .fillMaxWidth()
                    .padding(horizontal = 4f.dp)
                    .graphicsLayer(colorFilter = ColorFilter.tint(accentColor)),
                verticalAlignment = Alignment.CenterVertically,
                content = content
            )
        }

        Box(
            Modifier
                .padding(horizontal = 4f.dp)
                .graphicsLayer {
                    translationX =
                        if (isLtr) lensStart(dampedDragAnimation.value) + panelOffset
                        else size.width - lensStart(dampedDragAnimation.value) - lensWidth(dampedDragAnimation.value) + panelOffset
                    // Minimizada: la pastilla ya es la pestaña activa; la lente desaparece.
                    alpha = 1f - compactProgress()
                }
                .then(interactiveHighlight.gestureModifier)
                .then(dampedDragAnimation.modifier)
                .drawBackdrop(
                    backdrop = if (lite) tabsBackdrop else rememberCombinedBackdrop(backdrop, tabsBackdrop),
                    shape = { Capsule() },
                    effects = {
                        val progress = dampedDragAnimation.pressProgress
                        if (!lite) lens(
                            10f.dp.toPx() * progress,
                            14f.dp.toPx() * progress,
                            chromaticAberration = true
                        )
                    },
                    highlight = {
                        val progress = dampedDragAnimation.pressProgress
                        Highlight.Default.copy(alpha = progress)
                    },
                    shadow = {
                        val progress = dampedDragAnimation.pressProgress
                        Shadow(alpha = progress)
                    },
                    innerShadow = {
                        val progress = dampedDragAnimation.pressProgress
                        InnerShadow(
                            radius = 8f.dp * progress,
                            alpha = progress
                        )
                    },
                    layerBlock = {
                        scaleX = dampedDragAnimation.scaleX
                        scaleY = dampedDragAnimation.scaleY
                        val velocity = dampedDragAnimation.velocity / 10f
                        scaleX /= 1f - (velocity * 0.75f).fastCoerceIn(-0.2f, 0.2f)
                        scaleY *= 1f - (velocity * 0.25f).fastCoerceIn(-0.2f, 0.2f)
                    },
                    onDrawSurface = {
                        val progress = dampedDragAnimation.pressProgress
                        drawRect(
                            if (isLightTheme) Color.Black.copy(0.1f)
                            else Color.White.copy(0.1f),
                            alpha = 1f - progress
                        )
                        drawRect(Color.Black.copy(alpha = 0.03f * progress))
                    }
                )
                .compactHeight(lensHeight, compactProgress)
                .then(
                    if (tabWeights == null) Modifier.fillMaxWidth(1f / tabsCount)
                    // Ancho al medir, solo con pesos distintos (al pasar de una pestaña a otra cambia).
                    else Modifier.layout { measurable, constraints ->
                        val w = lensWidth(dampedDragAnimation.value).fastRoundToInt().coerceAtLeast(0)
                        val placeable = measurable.measure(constraints.copy(minWidth = w, maxWidth = w))
                        layout(placeable.width, placeable.height) { placeable.place(0, 0) }
                    }
                )
        )

        Box(Modifier.matchParentSize()) { overlay() }
    }
}

/** Alto de la barra minimizada (iOS 26: el del miniplayer). */
val CompactBarHeight = 50f.dp

/** Alto interpolado al medir: [full] desplegada, 14 dp menos minimizada (la barra pasa de 64 a 50 dp). */
private fun Modifier.compactHeight(full: androidx.compose.ui.unit.Dp, progress: () -> Float): Modifier = layout { measurable, constraints ->
    val h = (full - (64f.dp - CompactBarHeight) * progress().fastCoerceIn(0f, 1f)).roundToPx()
    val placeable = measurable.measure(constraints.copy(minHeight = h, maxHeight = h))
    layout(placeable.width, placeable.height) { placeable.place(0, 0) }
}
