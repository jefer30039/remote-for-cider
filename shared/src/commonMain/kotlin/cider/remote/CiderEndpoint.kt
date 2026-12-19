package cider.remote

import kotlinx.serialization.Serializable

/** Dónde escucha Cider (o el puente que lo reenvía). */
@Serializable
data class CiderEndpoint(
    val host: String,
    val port: Int = DEFAULT_PORT,
) {
    val httpBase: String get() = "http://$host:$port"
    val wsBase: String get() = "ws://$host:$port"

    companion object {
        const val DEFAULT_PORT = 10767

        /**
         * Cabecera `Host` de todas las peticiones a Cider. Cider 4.1 responde `{"error":"FORBIDDEN_HOST"}` (403) a
         * cualquier petición cuya `Host` no sea `127.0.0.1`/`localhost` si le llega desde el propio PC, que es lo que
         * pasa con el puente (socat/netsh reenvían la conexión tal cual y el teléfono manda `Host: <IP>:10768`).
         * Solo mira el nombre, no el puerto. Cider 4.0 no la miraba, así que vale para las dos.
         */
        const val LOOPBACK_HOST = "127.0.0.1:10767"
    }
}
