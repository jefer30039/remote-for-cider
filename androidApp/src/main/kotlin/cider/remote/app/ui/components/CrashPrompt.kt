package cider.remote.app.ui.components

import android.content.ClipData
import android.content.ClipboardManager
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import cider.remote.app.R
import cider.remote.app.data.CrashReports
import cider.remote.app.ui.Apple
import kotlinx.coroutines.delay

/**
 * Si la app se cerró la última vez, pregunta si enviar el informe ([CrashReports]): Enviar (issue de GitHub
 * relleno), Ahora no, o copiarlo. Es un [ConfirmDialog]: de vidrio en el modo completo si hay
 * `LocalGlassBackdrop` (dentro de MainScreen) y opaco en el modo rendimiento o en la bienvenida, que no tiene fondo
 * de vidrio. Sale un momento después de abrir, para que se vea la app detrás del vidrio.
 */
@Composable
fun CrashPrompt() {
    val context = LocalContext.current
    var report by remember { mutableStateOf(CrashReports.pending(context)) }
    var ready by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(700); ready = true }
    val text = report?.takeIf { ready } ?: return
    val uri = LocalUriHandler.current
    fun done() { CrashReports.clear(context); report = null }
    val copied = stringResource(R.string.crash_copied)
    ConfirmDialog(
        title = stringResource(R.string.crash_title), text = stringResource(R.string.crash_body),
        confirm = stringResource(R.string.crash_send), confirmColor = Apple.colors.accent,
        cancel = stringResource(R.string.crash_later), onDismiss = ::done,
        extra = stringResource(R.string.crash_copy) to {
            context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Remote for Cider", text))
            Toast.makeText(context, copied, Toast.LENGTH_SHORT).show()
            done()
        },
    ) {
        runCatching { uri.openUri(CrashReports.issueUrl(text)) }
        done()
    }
}
