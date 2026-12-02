package cider.remote.app.ui

import kotlinx.coroutines.launch
import androidx.lifecycle.lifecycleScope
import android.Manifest
import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cider.remote.app.app
import cider.remote.app.playback.PlaybackService
import cider.remote.app.session.SessionState
import cider.remote.app.ui.pairing.PairingScreen
import cider.remote.app.R

class MainActivity : ComponentActivity() {
    private val notificationPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Antes de super.onCreate: la pantalla de arranque sigue mientras la sesión carga.
        SplashExit.install(this) { app.session.state.value == SessionState.Loading }
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) AppleMusicLinks.from(intent)?.let { AppleMusicLinks.pending.value = it }
        // Teléfono: solo vertical. Tablet (≥ 600 dp, el mismo umbral que el diseño ancho): libre.
        requestedOrientation = if (resources.configuration.smallestScreenWidthDp >= 600) {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        } else {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        setContent {
            CiderTheme {
                androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
                    androidx.compose.runtime.CompositionLocalProvider(LocalWindowLayout provides WindowLayout(maxWidth, maxHeight)) {
                        Surface(Modifier.fillMaxSize()) { Root() }
                    }
                }
            }
        }
    }

    // Un enlace de Apple Music con la app ya abierta (launchMode singleTask).
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        AppleMusicLinks.from(intent)?.let { AppleMusicLinks.pending.value = it }
    }

    // Al entrar en la app se comprueba que el PC siga donde estaba; si no, se busca en la red.
    override fun onStart() {
        super.onStart()
        app.session.onAppForeground()
        // Busca actualizaciones cada vez que se abre la app (también al volver de segundo plano).
        lifecycleScope.launch { app.updates.checkIfDue() }
    }

    override fun onStop() {
        app.session.onAppBackground()
        super.onStop()
    }

    @Composable
    private fun Root() {
        val session = app.session
        val state by session.state.collectAsStateWithLifecycle()
        // Emparejado, el aviso de cierre lo enseña MainScreen (ahí tiene el fondo para el vidrio).
        if (state == SessionState.NotPaired) cider.remote.app.ui.components.CrashPrompt()
        when (val s = state) {
            SessionState.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            SessionState.NotPaired -> PairingScreen(onPaired = {
                // Quien empareja por primera vez no ve las novedades de la versión que acaba de instalar.
                cider.remote.app.ui.components.WhatsNew.markSeen(this@MainActivity, app.updates.installedVersion)
                session.save(it)
            })
            is SessionState.Paired -> {
                LaunchedEffect(s.remote) {
                    PlaybackService.start(this@MainActivity)
                    // El permiso de notificaciones (controles en la notificación y la pantalla de bloqueo) se pide
                    // ya conectado a Cider, no al abrir la app por primera vez encima de la bienvenida.
                    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    }
                }
                MainScreen(remote = s.remote, connection = s.connection, onForget = session::forget)
            }
        }
    }
}
