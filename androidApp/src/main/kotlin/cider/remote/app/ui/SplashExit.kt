package cider.remote.app.ui

import android.animation.ValueAnimator
import android.graphics.RectF
import android.view.animation.PathInterpolator
import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.splashscreen.SplashScreenViewProvider

/**
 * Pantalla de arranque (pedida por el usuario el 2026-11-30: "que no haya momentos de pantalla negra o blanca"):
 * el fondo de la app con la nota y la onda grandes en el centro (`Theme.CiderRemote.Starting`,
 * `drawable/splash_icon.xml`). Se queda solo mientras la sesión carga (nunca se alarga a propósito) y al salir enlaza
 * con lo que hay debajo:
 * - **Bienvenida:** la nota se encoge y vuela hasta el icono del centro ([target], lo publica `PairingScreen`)
 *   mientras el fondo se desvanece; al llegar, el icono de vidrio aparece debajo y la nota se funde con él.
 * - **Resto:** la nota crece un poco y todo se desvanece (~0,3 s).
 */
object SplashExit {
    /** Lado del lienzo de 1024 del icono dentro del dibujo de 288 dp de la pantalla de arranque (`splash_icon.xml`). */
    private const val CanvasDp = 247f
    /** Lo que se ve del dibujo de 288 dp: el círculo central de 192 dp. */
    private const val VisibleDp = 192f
    private const val FlightMs = 480L

    /** Icono de la bienvenida en coordenadas de la ventana, si está en pantalla. */
    var target: RectF? = null

    /** El icono de la bienvenida espera oculto mientras la nota vuela hacia él. */
    val hideTarget = mutableStateOf(false)

    fun install(activity: ComponentActivity, keep: () -> Boolean) {
        val splash = activity.installSplashScreen()
        splash.setKeepOnScreenCondition { keep() }
        splash.setOnExitAnimationListener(::exit)
    }

    private fun exit(provider: SplashScreenViewProvider) {
        val view = provider.view
        val icon = provider.iconView
        val goal = target
        val ease = PathInterpolator(0.32f, 0f, 0.12f, 1f)
        if (goal == null || icon.width == 0) {
            icon.animate().scaleX(1.12f).scaleY(1.12f).setDuration(300).setInterpolator(ease).start()
            view.animate().alpha(0f).setDuration(300).setInterpolator(ease).withEndAction { provider.remove() }.start()
            return
        }
        val loc = IntArray(2)
        icon.getLocationInWindow(loc)
        // La vista del icono es solo el círculo visible de 192 dp, con el dibujo de 288 dp a tamaño real recortado
        // (medido en el POCO y la Xiaomi Pad: vista de 192 dp con un mapa de bits del mismo tamaño). Así que el lienzo
        // de 247 dp mide 247/192 de la vista.
        val canvas = icon.width * CanvasDp / VisibleDp
        val scale = goal.width() / canvas
        hideTarget.value = true
        icon.animate()
            .scaleX(scale).scaleY(scale)
            .translationX(goal.centerX() - (loc[0] + icon.width / 2f))
            .translationY(goal.centerY() - (loc[1] + icon.height / 2f))
            .setDuration(FlightMs).setInterpolator(ease)
            .start()
        // El recuadro de vidrio del icono empieza a aparecer debajo antes de que la nota llegue (Compose, 280 ms) y la
        // nota se funde con él al llegar: antes salía de golpe con la nota ya quieta y se notaba el salto.
        view.postDelayed({ hideTarget.value = false }, (FlightMs * 0.55f).toLong())
        view.animate().alpha(0f).setStartDelay((FlightMs * 0.8f).toLong()).setDuration(220)
            .withEndAction { provider.remove() }.start()
        // El fondo se desvanece mientras la nota vuela (la nota sigue opaca).
        view.background?.mutate()?.let { bg ->
            ValueAnimator.ofInt(255, 0).apply {
                duration = 380
                interpolator = ease
                addUpdateListener { bg.alpha = it.animatedValue as Int; view.invalidate() }
                start()
            }
        }
    }
}
