package cider.remote

import io.ktor.client.HttpClient
import io.ktor.client.plugins.websocket.webSocket
import io.ktor.client.request.header
import io.ktor.http.HttpHeaders
import io.ktor.websocket.Frame
import io.ktor.websocket.readText
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Mensaje crudo del canal `API:Playback`: `{type, data}`. */
data class RawEvent(val type: String, val data: JsonElement)

sealed interface SocketState {
    data object Connecting : SocketState
    data object Connected : SocketState
    data class Disconnected(val cause: Throwable?) : SocketState
}

/**
 * Cliente mínimo de Socket.IO (Engine.IO v4, solo transporte WebSocket).
 *
 * Cider emite los eventos sin pedir token. El flujo se reconecta solo
 * hasta que se cancela quien lo recoge.
 */
class CiderEvents(
    private val client: HttpClient,
    private val endpoint: CiderEndpoint,
    private val json: Json = CiderJson,
) {
    sealed interface Item {
        data class State(val state: SocketState) : Item
        data class Event(val event: RawEvent) : Item
    }

    fun stream(retryDelayMs: Long = 2_000): Flow<Item> = channelFlow {
        while (true) {
            send(Item.State(SocketState.Connecting))
            val cause = runCatching {
                client.webSocket(
                    "${endpoint.wsBase}/socket.io/?EIO=4&transport=websocket",
                    request = { header(HttpHeaders.Host, CiderEndpoint.LOOPBACK_HOST) }, // Cider 4.1: ver LOOPBACK_HOST
                ) {
                    // Vigilancia de silencio: el servidor manda un ping cada `pingInterval` y espera la respuesta
                    // `pingTimeout`; si en ese tiempo no llega nada, la conexión está muerta aunque el socket siga
                    // "abierto" (Wi-Fi cambiada, PC suspendido) y se reconecta. Antes se quedaba esperando hasta que
                    // el sistema cortara (lo vio la revisión de iOS).
                    var silenceLimitMs = DefaultSilenceLimitMs
                    while (true) {
                        val frame = try {
                            withTimeoutOrNull(silenceLimitMs) { incoming.receive() }
                                ?: throw SilenceTimeout(silenceLimitMs)
                        } catch (_: ClosedReceiveChannelException) {
                            break
                        }
                        if (frame !is Frame.Text) continue
                        val text = frame.readText()
                        when {
                            // Engine.IO OPEN: abrir el namespace por defecto y leer el ritmo de pings.
                            text.startsWith("0") -> {
                                silenceLimitMs = openSilenceLimit(text.substring(1)) ?: DefaultSilenceLimitMs
                                send(Frame.Text("40"))
                            }
                            // Engine.IO PING → PONG.
                            text == "2" -> send(Frame.Text("3"))
                            // Socket.IO CONNECT confirmado.
                            text.startsWith("40") -> this@channelFlow.send(Item.State(SocketState.Connected))
                            // Socket.IO EVENT: 42["canal", payload]
                            text.startsWith("42") -> parseEvent(text.substring(2))?.let {
                                this@channelFlow.send(Item.Event(it))
                            }
                        }
                    }
                }
            }.exceptionOrNull()
            send(Item.State(SocketState.Disconnected(cause)))
            delay(retryDelayMs)
        }
    }

    /** `pingInterval + pingTimeout` del OPEN de Engine.IO (`{"sid":…,"pingInterval":25000,"pingTimeout":20000}`). */
    private fun openSilenceLimit(payload: String): Long? = runCatching {
        val open = json.parseToJsonElement(payload) as JsonObject
        val interval = open["pingInterval"]?.jsonPrimitive?.content?.toLong() ?: return null
        val timeout = open["pingTimeout"]?.jsonPrimitive?.content?.toLong() ?: return null
        interval + timeout + SilenceSlackMs
    }.getOrNull()

    /** El servidor dejó de mandar nada (ni pings) más tiempo del que permite Engine.IO. */
    class SilenceTimeout(limitMs: Long) : Exception("Sin noticias del servidor en $limitMs ms")

    private fun parseEvent(payload: String): RawEvent? = runCatching {
        val array = json.parseToJsonElement(payload) as JsonArray
        if (array.getOrNull(0)?.jsonPrimitive?.content != CHANNEL) return null
        val body = array.getOrNull(1) as? JsonObject ?: return null
        val type = body["type"]?.jsonPrimitive?.content ?: return null
        RawEvent(type, body["data"] ?: JsonNull)
    }.getOrNull()

    companion object {
        const val CHANNEL = "API:Playback"
        /** Valores por defecto de Engine.IO (25 s + 20 s) más margen, por si el OPEN no los trae. */
        private const val SilenceSlackMs = 5_000L
        private const val DefaultSilenceLimitMs = 25_000L + 20_000L + SilenceSlackMs
    }
}
