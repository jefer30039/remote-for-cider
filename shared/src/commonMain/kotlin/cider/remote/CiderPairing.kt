package cider.remote

import io.ktor.client.HttpClient
import io.ktor.network.selector.SelectorManager
import io.ktor.network.sockets.aSocket
import io.ktor.network.sockets.openReadChannel
import io.ktor.network.sockets.openWriteChannel
import io.ktor.utils.io.ByteReadChannel
import io.ktor.utils.io.readByteArray
import io.ktor.utils.io.readRemaining
import kotlinx.io.readByteArray as readAllBytes
import io.ktor.utils.io.readUTF8Line
import io.ktor.utils.io.writeStringUtf8
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerialName

/** Permisos que se pueden pedir al emparejar. */
enum class Scope(val wire: String) {
    Playback("playback"),
    Queue("queue"),
    Library("library"),
    Audio("audio"),
    Account("account"),
}

sealed interface PairingResult {
    data class Approved(val token: String, val scopes: List<String>) : PairingResult
    /** El usuario pulsó "denegar". Tras 3 en 5 min, Cider bloquea 15 min. */
    data object Denied : PairingResult
    /** Nadie respondió al diálogo en 2 minutos. */
    data object TimedOut : PairingResult
    /** Ya hay otro diálogo abierto o hay que esperar ([retryAfterSec]). */
    data class TryLater(val code: String, val retryAfterSec: Int?) : PairingResult
    data class Failed(val error: Throwable) : PairingResult
}

/**
 * Pide un token a Cider. Cider muestra un diálogo y la petición queda
 * abierta hasta que el usuario responde (máx. 2 min).
 *
 * Va por un socket propio y no por Ktor: Cider crea su servidor con `connectionTimeout: 3e4` (Fastify), que cierra
 * a los 30 s un socket sin tráfico aunque el diálogo siga abierto; si el usuario tardaba más en aprobar, la app se
 * quedaba sin token y, mientras el diálogo seguía en pantalla, los reintentos salían rechazados (y contaban para el
 * bloqueo de 15 min). Mientras se espera se manda "\r\n" cada 10 s: HTTP admite líneas vacías antes de una petición,
 * Cider las ignora y el socket no llega a estar inactivo (comprobado por la sesión de iOS contra Cider 4.0.9.1).
 * [client] se conserva por compatibilidad con quien ya lo construye así.
 */
class CiderPairing(@Suppress("unused") private val client: HttpClient? = null) {

    @Serializable
    private data class Request(
        @SerialName("app_name") val appName: String,
        val scopes: List<String>,
    )

    @Serializable
    private data class Granted(val token: String, val scopes: List<String>)

    @Serializable
    private data class Response(val data: Granted)

    private class RawResponse(val status: Int, val headers: Map<String, String>, val body: String)

    suspend fun request(
        endpoint: CiderEndpoint,
        appName: String,
        scopes: Set<Scope>,
    ): PairingResult = try {
        val json = CiderJson.encodeToString(Request.serializer(), Request(appName, scopes.map { it.wire }))
        // En Dispatchers.IO: `connect` de ktor-network bloquea el hilo que lo llama y en Android, desde la corrutina
        // de la pantalla (hilo principal), daba NetworkOnMainThreadException al instante (desde la 1.6.9 emparejar
        // fallaba siempre en Android; solo se había probado en el PC).
        val response = withTimeout(150_000) { withContext(Dispatchers.IO) { exchange(endpoint, json) } }
        if (response.status in 200..299) {
            val granted = CiderJson.decodeFromString(Response.serializer(), response.body).data
            PairingResult.Approved(granted.token, granted.scopes)
        } else {
            val e = ciderException(response.status, response.body)
            when (e.code) {
                "AUTH_REQUEST_DENIED" -> PairingResult.Denied
                "AUTH_REQUEST_TIMEOUT" -> PairingResult.TimedOut
                else -> if (e.status == 409 || e.status == 429) {
                    PairingResult.TryLater(e.code, response.headers["retry-after"]?.trim()?.toIntOrNull())
                } else {
                    PairingResult.Failed(e)
                }
            }
        }
    } catch (e: kotlin.coroutines.cancellation.CancellationException) {
        throw e
    } catch (e: Throwable) {
        PairingResult.Failed(e)
    }

    private suspend fun exchange(endpoint: CiderEndpoint, json: String): RawResponse {
        val selector = SelectorManager(Dispatchers.IO)
        try {
            val socket = aSocket(selector).tcp().connect(endpoint.host, endpoint.port)
            try {
                val input = socket.openReadChannel()
                val output = socket.openWriteChannel(autoFlush = false)
                val bytes = json.encodeToByteArray()
                output.writeStringUtf8(
                    "POST /api/v2/auth/request HTTP/1.1\r\n" +
                        "Host: ${CiderEndpoint.LOOPBACK_HOST}\r\n" + // Cider 4.1: ver LOOPBACK_HOST
                        "Content-Type: application/json\r\n" +
                        "Accept: application/json\r\n" +
                        "Content-Length: ${bytes.size}\r\n" +
                        "\r\n",
                )
                output.writeStringUtf8(json)
                output.flush()
                return coroutineScope {
                    val keepAlive = launch {
                        while (true) {
                            delay(10_000)
                            output.writeStringUtf8("\r\n")
                            output.flush()
                        }
                    }
                    try {
                        readResponse(input)
                    } finally {
                        keepAlive.cancel()
                    }
                }
            } finally {
                socket.close()
            }
        } finally {
            selector.close()
        }
    }

    private suspend fun readResponse(input: ByteReadChannel): RawResponse {
        val statusLine = input.readUTF8Line() ?: throw IllegalStateException("Cider cerró la conexión sin responder")
        val status = statusLine.split(' ').getOrNull(1)?.toIntOrNull()
            ?: throw IllegalStateException("Respuesta no válida: ${statusLine.take(80)}")
        val headers = mutableMapOf<String, String>()
        while (true) {
            val line = input.readUTF8Line() ?: break
            if (line.isEmpty()) break
            val colon = line.indexOf(':')
            if (colon > 0) headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
        }
        val length = headers["content-length"]?.toIntOrNull()
        val body = when {
            length != null -> input.readByteArray(length)
            headers["transfer-encoding"]?.contains("chunked", ignoreCase = true) == true -> readChunked(input)
            else -> input.readRemaining().readAllBytes()
        }
        return RawResponse(status, headers, body.decodeToString())
    }

    private suspend fun readChunked(input: ByteReadChannel): ByteArray {
        var out = ByteArray(0)
        while (true) {
            val size = input.readUTF8Line()?.substringBefore(';')?.trim()?.toIntOrNull(16) ?: break
            if (size == 0) break
            out += input.readByteArray(size)
            input.readUTF8Line()
        }
        return out
    }
}
