package cider.remote

import kotlin.experimental.ExperimentalNativeApi

/**
 * Para el informe de cierres de iOS (`CrashReports.swift`): una excepción de Kotlin que nadie captura (una
 * corrutina sin manejador, o una función sin `@Throws` llamada desde Swift) cierra la app. Antes de que el runtime
 * aborte, [install] entrega a Swift el error y su traza de Kotlin para que los guarde; el aviso sale al volver a
 * abrir la app.
 */
object CrashHook {
    @OptIn(ExperimentalNativeApi::class)
    fun install(report: (error: String, trace: String) -> Unit) {
        setUnhandledExceptionHook { error ->
            runCatching {
                report(
                    (error::class.qualifiedName ?: "Throwable") + (error.message?.let { ": $it" } ?: ""),
                    error.stackTraceToString(),
                )
            }
            // Lo que hacía el manejador por defecto: dejar la traza en la consola. Al volver, el runtime aborta.
            error.printStackTrace()
        }
    }

    /** Solo para probar el informe en el simulador (`-demoCrashNow kotlin`): lanza sin `@Throws`. */
    fun crashForTesting() {
        throw IllegalStateException("crashForTesting 192.168.0.110")
    }
}
