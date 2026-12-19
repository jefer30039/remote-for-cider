package cider.remote.app.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import cider.remote.CiderEndpoint
import io.ktor.client.HttpClient
import io.ktor.client.plugins.timeout
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpHeaders
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.ConnectException
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.net.SocketTimeoutException

/**
 * Busca el PC con Cider en la red del dispositivo, probando el puerto del puente
 * en cada dirección de la subred. Así la app sigue funcionando si cambia la IP del PC.
 */
class PcFinder(private val context: Context, private val http: HttpClient) {

    /**
     * Con [token], solo vale el Cider que acepte ese token (el emparejado).
     * Sin token, cualquier Cider que responda "falta token" (para emparejar).
     * Devuelve la IP o null si no aparece en [budgetMs].
     */
    suspend fun find(port: Int, token: String?, preferred: String? = null, budgetMs: Long = 8_000): String? {
        val candidates = candidates(preferred)
        if (candidates.isEmpty()) return null
        val found = CompletableDeferred<String>()
        withTimeoutOrNull(budgetMs) {
            coroutineScope {
                val gate = Semaphore(48)
                val jobs = candidates.map { ip ->
                    launch {
                        gate.withPermit {
                            if (!found.isCompleted && isCider(ip, port, token)) found.complete(ip)
                        }
                    }
                }
                launch {
                    jobs.forEach { it.join() }
                    found.complete("")
                }
                found.await()
                // Encontrado (o agotado): cortar las sondas que sigan en marcha.
                coroutineContext.cancelChildren()
            }
        }
        return found.takeIf { it.isCompleted }?.getCompleted()?.ifEmpty { null }
    }

    /**
     * Como [find] sin token (para emparejar), pero si no aparece Cider dice además si en alguna dirección respondió
     * el **puente** sin Cider detrás (el puerto acepta la conexión y la cierra: Cider está cerrado o con la API
     * apagada). Primero se prueba la conexión TCP y solo a las que aceptan se les pide `/client/info`.
     */
    suspend fun scan(port: Int, budgetMs: Long = 8_000): ScanResult {
        val candidates = if (simulatedNoNetwork()) emptyList() else candidates(null)
        if (candidates.isEmpty()) return ScanResult(null, null, localNetwork = false)
        val found = CompletableDeferred<String>()
        var bridgeOnly: String? = null
        val lan = lanNetwork()
        withTimeoutOrNull(budgetMs) {
            coroutineScope {
                val gate = Semaphore(48)
                val jobs = candidates.map { ip ->
                    launch {
                        gate.withPermit {
                            if (found.isCompleted) return@withPermit
                            when (probe(ip, port, lan = lan)) {
                                Probe.Cider -> found.complete(ip)
                                Probe.BridgeOnly -> if (bridgeOnly == null) bridgeOnly = ip
                                else -> Unit
                            }
                        }
                    }
                }
                launch {
                    jobs.forEach { it.join() }
                    found.complete("")
                }
                found.await()
                coroutineContext.cancelChildren()
            }
        }
        val cider = found.takeIf { it.isCompleted }?.getCompleted()?.ifEmpty { null }
        return ScanResult(cider, bridgeOnly.takeIf { cider == null }, localNetwork = true)
    }

    /** Qué pasa en una dirección concreta (la escrita a mano cuando falla el emparejamiento). */
    suspend fun check(ip: String, port: Int): HostCheck = when (probe(ip, port, connectMs = 2_000, lan = lanNetwork()?.takeIf { onLan(it, ip) })) {
        Probe.Cider -> HostCheck.Cider
        Probe.BridgeOnly -> HostCheck.CiderClosed
        Probe.Refused -> HostCheck.BridgeStopped
        // Algo que no es el puente (otro servicio en ese puerto) o nada: para quien usa la app, "no responde".
        Probe.Other, Probe.Silent -> HostCheck.Silent
    }

    /** Si el dispositivo tiene alguna red local (Wi-Fi, Ethernet, hotspot o anclaje) donde buscar. */
    fun hasLocalNetwork(): Boolean = !simulatedNoNetwork() && candidates(null).isNotEmpty()

    /**
     * Solo en la copia de depuración: `adb shell setprop debug.cider.sinred 1` hace como si no hubiera red local
     * (para ver ese caso de la bienvenida sin perder la conexión de adb). `setprop debug.cider.sinred 0` lo quita.
     */
    private fun simulatedNoNetwork(): Boolean {
        if (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return false
        return runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, "debug.cider.sinred") == "1"
        }.getOrDefault(false)
    }

    /** Si hay una VPN activa: muchas no dejan ver la red de casa. */
    fun vpnActive(): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return false
        return cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
    }

    private enum class Probe { Cider, BridgeOnly, Other, Refused, Silent }

    /**
     * La Wi-Fi o Ethernet de verdad (no la VPN). Las sondas de la red local salen por ella: con Tailscale activo, la
     * conexión de la app a cualquier dirección pasaba por la VPN, que la aceptaba y la cerraba al momento (lo mismo que
     * el puente con Cider cerrado): en una Wi-Fi ajena salían "puentes" en 10.202.202.87, 10.202.201.113… que desde
     * el propio teléfono no existían ("No route to host"). 2026-12-02.
     */
    @Suppress("DEPRECATION")
    private fun lanNetwork(): android.net.Network? {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return null
        return cm.allNetworks.firstOrNull { n ->
            val c = cm.getNetworkCapabilities(n) ?: return@firstOrNull false
            !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }
    }

    /** Si [ip] está en la subred de [network] (una dirección escrita a mano de la Wi-Fi sale por ella; la de Tailscale, por la VPN). */
    private fun onLan(network: android.net.Network, ip: String): Boolean = runCatching {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return false
        val target = java.net.InetAddress.getByName(ip) as? Inet4Address ?: return false
        cm.getLinkProperties(network)?.linkAddresses.orEmpty().any { la ->
            val own = la.address as? Inet4Address ?: return@any false
            val prefix = la.prefixLength
            val mask = if (prefix == 0) 0L else (0xFFFFFFFFL shl (32 - prefix)) and 0xFFFFFFFFL
            (own.toLong() and mask) == (target.toLong() and mask)
        }
    }.getOrDefault(false)

    /**
     * Qué hay en [ip]:[port], con un socket a mano (petición HTTP/1.0 a `/api/v2/client/info` sin token):
     * - Cider: contesta pidiendo el token (`UNAUTHORIZED_APP_TOKEN`) o con su información (`framework`).
     * - BridgeOnly: acepta y **cierra sin contestar nada** (EOF o reinicio): es lo que hace el puente (socat o
     *   portproxy de Windows) cuando no hay nada en 127.0.0.1:10767, o sea Cider cerrado.
     * - Other: contesta otra cosa o acepta y se queda callado. Antes contaba como "puente" cualquier cosa que
     *   aceptara la conexión, y en una Wi-Fi ajena salió "el puente funciona en 10.202.202.134" (2026-12-02).
     * - Refused: la máquina rechaza el puerto. Silent: no hay respuesta a la conexión.
     */
    private suspend fun probe(ip: String, port: Int, connectMs: Int = 600, lan: android.net.Network? = null): Probe = withContext(Dispatchers.IO) {
        val socket = lan?.let { runCatching { it.socketFactory.createSocket() }.getOrNull() } ?: Socket()
        try {
            try {
                socket.connect(InetSocketAddress(ip, port), connectMs)
            } catch (e: ConnectException) {
                return@withContext if (e.message?.contains("refused", ignoreCase = true) == true) Probe.Refused else Probe.Silent
            } catch (_: java.io.IOException) {
                return@withContext Probe.Silent
            }
            try {
                socket.soTimeout = 1_500
                socket.getOutputStream().apply {
                    write("GET /api/v2/client/info HTTP/1.0\r\nHost: ${CiderEndpoint.LOOPBACK_HOST}\r\n\r\n".toByteArray())
                    flush()
                }
                val input = socket.getInputStream()
                val buffer = java.io.ByteArrayOutputStream()
                val chunk = ByteArray(1024)
                while (buffer.size() < 8_192) {
                    val n = input.read(chunk)
                    if (n < 0) break
                    buffer.write(chunk, 0, n)
                }
                val text = buffer.toString(Charsets.UTF_8.name())
                when {
                    text.isEmpty() -> Probe.BridgeOnly
                    // FORBIDDEN_HOST: Cider 4.1 (no debería salir, la cabecera Host ya va bien; por si acaso).
                    "UNAUTHORIZED_APP_TOKEN" in text || "\"framework\"" in text || "FORBIDDEN_HOST" in text -> Probe.Cider
                    else -> Probe.Other
                }
            } catch (_: SocketTimeoutException) {
                Probe.Other
            } catch (_: java.io.IOException) {
                // Reinicio de la conexión justo después de aceptarla: el puente sin Cider detrás.
                Probe.BridgeOnly
            }
        } finally {
            runCatching { socket.close() }
        }
    }

    /**
     * Qué dice Cider de [token] en [ip]: lo acepta (200), lo rechaza (401/403) o no contesta a tiempo. Solo un
     * rechazo explícito cuenta como "no acepta esta app": un tiempo agotado justo después de que el puerto contestara
     * no (falso positivo que vio la sesión de iOS; la acción de ese caso olvida el PC).
     */
    suspend fun tokenStatus(ip: String, port: Int, token: String): TokenStatus = runCatching {
        val response = http.get("http://$ip:$port/api/v2/client/info") {
            header(HttpHeaders.Host, CiderEndpoint.LOOPBACK_HOST)
            header("apptoken", token)
            timeout { connectTimeoutMillis = 2_000; requestTimeoutMillis = 4_000; socketTimeoutMillis = 4_000 }
        }
        when (response.status.value) {
            200 -> TokenStatus.Accepted
            // Un 403 FORBIDDEN_HOST (Cider 4.1 con la cabecera Host mal) no dice nada del token: no olvidar el PC.
            401, 403 -> if ("FORBIDDEN_HOST" in response.bodyAsText()) TokenStatus.NoAnswer else TokenStatus.Rejected
            else -> TokenStatus.NoAnswer
        }
    }.getOrDefault(TokenStatus.NoAnswer)

    /** Si Cider responde en [ip] (con [token], o pidiéndolo si no hay). */
    suspend fun answers(ip: String, port: Int, token: String?): Boolean = isCider(ip, port, token)

    private suspend fun isCider(ip: String, port: Int, token: String?): Boolean = runCatching {
        val response = http.get("http://$ip:$port/api/v2/client/info") {
            header(HttpHeaders.Host, CiderEndpoint.LOOPBACK_HOST)
            if (token != null) header("apptoken", token)
            timeout { connectTimeoutMillis = 600; requestTimeoutMillis = 1_200; socketTimeoutMillis = 1_200 }
        }
        val body = response.bodyAsText()
        if (token != null) response.status.value == 200 && "framework" in body
        else response.status.value == 403 && "UNAUTHORIZED_APP_TOKEN" in body
    }.getOrDefault(false)

    /**
     * Direcciones de las redes locales del dispositivo, primero [preferred]:
     * la Wi-Fi/Ethernet activa y también las que comparte, como su **hotspot**
     * (el PC conectado al hotspot del teléfono es un caso normal; entonces la red
     * activa del teléfono son los datos móviles). Se excluyen datos móviles y VPN.
     * Subredes mayores que /22 se limitan a la /24 propia para no tardar demasiado.
     */
    private fun candidates(preferred: String?): List<String> {
        val subnets = mutableListOf<Pair<Long, Int>>() // (dirección propia, prefijo)
        // Red activa, si es Wi-Fi o Ethernet.
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val network = cm?.activeNetwork
        val caps = network?.let { cm.getNetworkCapabilities(it) }
        // Con una VPN activa (Tailscale…), la red activa es la de la VPN aunque diga también Wi-Fi: sus direcciones
        // (100.x/32 en Tailscale) no son la red de casa y al probar sus vecinas apareció un "puente" falso en
        // 100.126.221.78 (2026-12-02). La Wi-Fi de verdad llega por las interfaces de abajo.
        if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != true && (
            caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true)
        ) {
            cm.getLinkProperties(network)?.linkAddresses?.filter { it.address is Inet4Address }
                ?.forEach { subnets += it.address.toLong() to it.prefixLength }
        }
        // Resto de interfaces locales: hotspot (wlan*, ap*, swlan*), anclaje USB/Bluetooth…
        runCatching {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
                .filter { it.isUp && !it.isLoopback && LOCAL_IFACE.matches(it.name) }
                .flatMap { it.interfaceAddresses }
                .filter { it.address is Inet4Address && it.address.isSiteLocalAddress }
                .forEach { subnets += it.address.toLong() to it.networkPrefixLength.toInt() }
        }
        val hosts = subnets.distinct().flatMap { (own, prefixLength) ->
            val prefix = prefixLength.coerceIn(22, 30)
            val mask = (0xFFFFFFFFL shl (32 - prefix)) and 0xFFFFFFFFL
            val net = own and mask
            val size = 1L shl (32 - prefix)
            (1 until size - 1).map { net + it }.filter { it != own }
                // Primero las más cercanas a la propia: el PC suele estar cerca.
                .sortedBy { kotlin.math.abs(it - own) }
        }.map { ip -> listOf(24, 16, 8, 0).joinToString(".") { ((ip shr it) and 0xFF).toString() } }
        return (listOfNotNull(preferred) + hosts).distinct()
    }

    private fun java.net.InetAddress.toLong(): Long =
        address.fold(0L) { acc, b -> (acc shl 8) or (b.toLong() and 0xFF) }

    private companion object {
        /** Wi-Fi, hotspot, Ethernet y anclaje USB/Bluetooth; no datos móviles (rmnet, ccmni) ni VPN (tun). */
        val LOCAL_IFACE = Regex("""^(wlan|swlan|ap|softap|eth|rndis|usb|ncm|bt-pan|bnep).*""")
    }
}

/** Resultado de [PcFinder.scan]: Cider, o solo el puente (Cider cerrado), o nada; y si había red local donde buscar. */
data class ScanResult(val cider: String?, val bridgeOnly: String?, val localNetwork: Boolean)

/** Lo que responde una dirección en el puerto del puente. */
enum class HostCheck {
    /** Cider contesta: el problema es otro. */
    Cider,
    /** El puerto acepta y cierra: el puente funciona pero Cider no contesta. */
    CiderClosed,
    /** La máquina rechaza la conexión: está encendida pero el puente no corre. */
    BridgeStopped,
    /** Sin respuesta: dirección equivocada, PC apagado, otra red o un firewall. */
    Silent,
}

/** Respuesta de Cider a un token ([PcFinder.tokenStatus]). */
enum class TokenStatus { Accepted, Rejected, NoAnswer }
