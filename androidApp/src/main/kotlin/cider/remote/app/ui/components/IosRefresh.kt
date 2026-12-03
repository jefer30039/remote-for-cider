package cider.remote.app.ui.components

import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import cider.remote.app.ui.Apple
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Deslizar para actualizar como `UIRefreshControl` de iOS (pedido del usuario el 2026-11-30): al jalar desde arriba
 * la lista baja siguiendo al dedo con resistencia y en el hueco aparece un spinner gris de 8 rayitas que se van
 * dibujando una a una conforme baja; al soltar pasado el umbral la lista se queda abierta con el spinner girando
 * mientras [refreshing], y al acabar vuelve a subir. Sin pasar el umbral, la lista vuelve sin actualizar.
 * [top]: dónde empieza la lista (bajo la barra de estado); el spinner va centrado en el hueco que deja.
 */
@Composable
fun IosRefreshBox(refreshing: Boolean, onRefresh: () -> Unit, top: Dp, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    val threshold = with(density) { RefreshThreshold.toPx() }
    val rest = with(density) { RefreshRest.toPx() }
    val scope = rememberCoroutineScope()
    var pull by remember { mutableFloatStateOf(0f) }
    val refreshNow by rememberUpdatedState(onRefresh)
    val isRefreshing by rememberUpdatedState(refreshing)
    val settleBox = remember { object { var job: Job? = null } }
    fun animateTo(target: Float, fast: Boolean = false) {
        settleBox.job?.cancel()
        settleBox.job = scope.launch {
            animate(pull, target, animationSpec = if (fast) tween(260) else spring(dampingRatio = 1f, stiffness = 300f)) { v, _ -> pull = v }
        }
    }
    val connection = remember {
        object : NestedScrollConnection {
            // Subir con la lista abierta la cierra primero (y con ello el hueco del spinner).
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (source != NestedScrollSource.UserInput || available.y >= 0f || pull <= 0f) return Offset.Zero
                settleBox.job?.cancel()
                val used = maxOf(available.y, -pull)
                pull += used
                return Offset(0f, used)
            }

            // Lo que la lista no puede bajar (está arriba del todo) estira el hueco, con resistencia como en iOS.
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                if (source != NestedScrollSource.UserInput || available.y <= 0f) return Offset.Zero
                settleBox.job?.cancel()
                pull += available.y * 0.5f / (1f + pull / (threshold * 1.6f))
                return Offset(0f, available.y)
            }

            override suspend fun onPreFling(available: Velocity): Velocity {
                if (pull <= 0f) return Velocity.Zero
                when {
                    isRefreshing -> animateTo(rest)
                    pull >= threshold -> { refreshNow(); animateTo(rest) }
                    else -> animateTo(0f)
                }
                return available
            }
        }
    }
    // Al acabar de cargar, la lista sube; si la carga empieza sin gesto, no se abre.
    LaunchedEffect(refreshing) { if (!refreshing && pull > 0f) animateTo(0f, fast = true) }

    Box(modifier.nestedScroll(connection)) {
        Box(Modifier.graphicsLayer { translationY = pull }) { content() }
        val topPx = with(density) { top.toPx() }
        val sizePx = with(density) { SpinnerSize.toPx() }
        Box(
            Modifier.align(Alignment.TopCenter).size(SpinnerSize).graphicsLayer {
                translationY = topPx + pull / 2f - sizePx / 2f
                alpha = (pull / (rest * 0.5f)).coerceIn(0f, 1f)
            },
        ) {
            ActivitySpinner(spinning = refreshing, progress = { (pull / threshold).coerceIn(0f, 1f) })
        }
    }
}

/**
 * `UIActivityIndicatorView` de 8 rayitas: con [spinning] gira a saltos (una rayita cada 1/8 de segundo, la de cabeza
 * más opaca y las de detrás cada vez más tenues); si no, se dibujan tantas rayitas como diga [progress], desde las
 * 12 en el sentido del reloj.
 */
@Composable
fun ActivitySpinner(spinning: Boolean, progress: () -> Float, modifier: Modifier = Modifier, tint: androidx.compose.ui.graphics.Color? = null) {
    val color = tint ?: Apple.colors.secondaryLabel
    var head by remember { mutableLongStateOf(0L) }
    LaunchedEffect(spinning) {
        if (!spinning) return@LaunchedEffect
        val start = withFrameMillis { it }
        while (true) withFrameMillis { head = (it - start) / 125 }
    }
    Canvas(modifier.size(SpinnerSize)) {
        val c = center
        val r1 = size.minDimension * 0.25f
        val r2 = size.minDimension * 0.48f
        val stroke = size.minDimension * 0.1f
        val shown = if (spinning) Spokes else (progress() * Spokes).toInt()
        for (i in 0 until shown) {
            val angle = -PI / 2 + i * 2 * PI / Spokes
            val dir = Offset(cos(angle).toFloat(), sin(angle).toFloat())
            val alpha = if (spinning) {
                val behind = ((head % Spokes) - i + Spokes) % Spokes
                1f - behind / Spokes.toFloat() * 0.8f
            } else 0.75f
            drawLine(color.copy(alpha = color.alpha * alpha), c + dir * r1, c + dir * r2, stroke, StrokeCap.Round)
        }
    }
}

private const val Spokes = 8
private val SpinnerSize = 26.dp
/** Cuánto hay que bajar la lista (tras la resistencia) para que al soltar se actualice: todas las rayitas dibujadas. */
private val RefreshThreshold = 86.dp
/** Altura del hueco mientras carga. */
private val RefreshRest = 58.dp
