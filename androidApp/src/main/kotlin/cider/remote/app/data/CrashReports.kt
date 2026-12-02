package cider.remote.app.data

import android.content.Context
import android.net.Uri
import android.os.Build
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Informe de cierres sin servicios externos (2026-12-02, pedido del usuario: "la app se cierra a alguien y no te
 * enteras"). Al cerrarse por una excepción no capturada se guarda el error en `files/ultimo-cierre.txt` y se deja
 * seguir al manejador del sistema (la app se cierra como siempre). Al volver a abrirla, [pending] lo devuelve y
 * MainActivity pregunta si enviarlo: se abre un issue nuevo de GitHub con el texto ya escrito, que la persona puede
 * revisar antes de publicarlo. Nada sale del teléfono sin que lo envíe ella.
 *
 * El error va con los nombres de R8 (ofuscados): con la versión y el `r8-map-id` de la traza se traduce con
 * `retrace` y el `mapping.txt` de esa versión (se guarda uno por release; ver CLAUDE.md).
 */
object CrashReports {
    private const val FileName = "ultimo-cierre.txt"
    private const val MaxChars = 5_000

    fun install(context: Context) {
        val app = context.applicationContext
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            runCatching { File(app.filesDir, FileName).writeText(report(app, thread, error)) }
            previous?.uncaughtException(thread, error)
        }
    }

    /** El informe del último cierre, si lo hay y no se ha contestado aún. */
    fun pending(context: Context): String? =
        File(context.filesDir, FileName).takeIf { it.exists() }?.let { runCatching { it.readText() }.getOrNull() }

    fun clear(context: Context) {
        File(context.filesDir, FileName).delete()
    }

    /**
     * Página de "nuevo issue" de GitHub con el título y el informe rellenos. GitHub rechaza direcciones de más de
     * ~8 KB y la traza codificada crece (saltos y espacios ×3): se recorta el informe hasta que quepa en
     * [MaxUrl] (aviso de la sesión de iOS); "Copiar el informe" lleva el texto entero. `Uri.encode` codifica el
     * "+" como %2B (si no, GitHub lo leería como espacio).
     */
    fun issueUrl(report: String): String {
        val title = "Crash: " + (report.lineSequence().firstOrNull { it.startsWith("Error: ") }?.removePrefix("Error: ")?.take(80) ?: "app closed")
        fun url(text: String): String {
            val body = "<!-- Describe qué estabas haciendo / what were you doing? -->\n\n\n```\n$text\n```\n"
            return Uri.parse(UpdateChecker.REPO_URL + "/issues/new").buildUpon()
                .appendQueryParameter("title", title)
                .appendQueryParameter("body", body)
                .build().toString()
        }
        var text = report
        var result = url(text)
        while (result.length > MaxUrl && text.length > 200) {
            text = text.take((text.length * 0.85).toInt()).trimEnd() + "\n…"
            result = url(text)
        }
        return result
    }

    private const val MaxUrl = 7_000

    private fun report(context: Context, thread: Thread, error: Throwable): String {
        val info = runCatching { context.packageManager.getPackageInfo(context.packageName, 0) }.getOrNull()
        val version = "${info?.versionName} (${if (Build.VERSION.SDK_INT >= 28) info?.longVersionCode else @Suppress("DEPRECATION") info?.versionCode})"
        val trace = scrub(error.stackTraceToString()).let { if (it.length > MaxChars) it.take(MaxChars) + "\n…" else it }
        return buildString {
            appendLine("Error: ${scrub(error.javaClass.name + (error.message?.let { ": $it" } ?: "")).take(200)}")
            appendLine("App: $version")
            appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
            appendLine("Thread: ${thread.name}")
            appendLine("Time: ${SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date())}")
            appendLine()
            append(trace)
        }
    }

    /** Sin direcciones de la red de quien lo envía (los errores de conexión las llevan en el mensaje). */
    private fun scrub(text: String): String =
        text.replace(Regex("""\b\d{1,3}(\.\d{1,3}){3}\b"""), "<ip>")
}
