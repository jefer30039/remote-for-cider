package cider.remote

import io.ktor.client.HttpClient
import io.ktor.client.request.header
import io.ktor.client.request.request
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.HttpMethod
import io.ktor.http.contentType
import io.ktor.http.isSuccess
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.time.Duration.Companion.hours
import kotlin.time.TimeSource

/** Credenciales de MusicKit que da Cider con el permiso `account` (`GET /api/v2/client/tokens`). */
@Serializable
data class MusicKitTokens(val developerToken: String, val userToken: String, val storefront: String = "")

enum class AccountAccess {
    /** El token tiene el permiso `account`: se puede escribir en la cuenta de Apple Music. */
    Granted,
    /** Emparejado sin el permiso `account` (versiones anteriores de la app): hay que volver a aprobar en Cider. */
    NeedsPermission,
    /** Esta versión de Cider no tiene `/client/tokens`. */
    Unsupported,
}

/** Valoración de Apple Music: "Favorito" (antes "Me encanta") o "Sugerir menos". */
enum class Rating(val wire: Int) { Favorite(1), SuggestLess(-1) }

/**
 * Escritura en la cuenta de Apple Music del usuario, que el proxy `amapi/raw` de Cider no permite (solo GET):
 * con el permiso `account` Cider da las credenciales de MusicKit y se habla directamente con
 * `api.music.apple.com` (probado el 2026-11-30: valorar y quitar la valoración de una canción).
 * Apple solo acepta el token de desarrollador de Cider con `Origin: https://music.apple.com` (sin ella, 401).
 * El token de desarrollador caduca (~10 días cuando se probó): se vuelve a pedir a Cider cada 6 h o al primer 401/403.
 */
class AppleMusicAccount internal constructor(
    private val client: HttpClient,
    private val fetchTokens: suspend () -> MusicKitTokens,
) {
    private val mutex = Mutex()
    private var tokens: MusicKitTokens? = null
    private var fetchedAt = TimeSource.Monotonic.markNow()

    /** Si se puede usar la cuenta. Errores de red se propagan (no se sabe). */
    @Throws(Throwable::class)
    suspend fun access(): AccountAccess = try {
        tokens(refresh = false)
        AccountAccess.Granted
    } catch (e: CiderException) {
        when (e.status) {
            401, 403 -> AccountAccess.NeedsPermission
            404 -> AccountAccess.Unsupported
            else -> throw e
        }
    }

    /** Valoración actual, o null si no tiene. [type] estilo Apple Music (`songs`, `library-albums`…). */
    @Throws(Throwable::class)
    suspend fun rating(type: String, id: String): Rating? {
        val (t, i) = ref(type, id)
        val response = call(HttpMethod.Get, "/v1/me/ratings/$t/$i", okMissing = true) ?: return null
        val value = runCatching {
            CiderJson.parseToJsonElement(response.bodyAsText()).jsonObject["data"]!!.jsonArray[0]
                .jsonObject["attributes"]!!.jsonObject["value"]!!.jsonPrimitive.int
        }.getOrNull()
        return Rating.entries.firstOrNull { it.wire == value }
    }

    /** Pone o quita ([rating] null) la valoración. */
    @Throws(Throwable::class)
    suspend fun setRating(type: String, id: String, rating: Rating?) {
        val (t, i) = ref(type, id)
        if (rating == null) call(HttpMethod.Delete, "/v1/me/ratings/$t/$i", okMissing = true)
        else call(HttpMethod.Put, "/v1/me/ratings/$t/$i", body = """{"type":"rating","attributes":{"value":${rating.wire}}}""")
    }

    /** Añade a la biblioteca un elemento del catálogo (`songs`, `albums`, `playlists`, `music-videos`). */
    @Throws(Throwable::class)
    suspend fun addToLibrary(type: String, id: String) {
        val (t, i) = ref(type, id)
        require(!t.startsWith("library-")) { "Ya está en la biblioteca" }
        call(HttpMethod.Post, "/v1/me/library?ids[$t]=$i")
    }

    /**
     * Id en la biblioteca (`l.…`, `p.…`, `i.…`) de un elemento del catálogo, o null si no está (`relate=library`: la
     * relación trae el elemento de la biblioteca o viene vacía; probado el 2026-11-30). El proxy `amapi/raw` de Cider
     * pierde esa relación, por eso va por aquí. Con un elemento que ya es de la biblioteca devuelve su id.
     */
    @Throws(Throwable::class)
    suspend fun libraryId(type: String, id: String): String? {
        val (t, i) = ref(type, id)
        if (t.startsWith("library-")) return i
        val storefront = tokens(refresh = false).storefront.ifEmpty { "us" }
        val response = call(HttpMethod.Get, "/v1/catalog/$storefront/$t/$i?relate=library", okMissing = true) ?: return null
        return runCatching {
            CiderJson.parseToJsonElement(response.bodyAsText()).jsonObject["data"]!!.jsonArray[0].jsonObject["relationships"]
                ?.jsonObject?.get("library")?.jsonObject?.get("data")?.jsonArray?.firstOrNull()?.jsonObject?.get("id")?.jsonPrimitive?.content
        }.getOrNull()
    }

    /**
     * Quita de la biblioteca. La API pública no lo permite (`DELETE` en api.music.apple.com da 401); el servidor que
     * usa la web de Apple Music, amp-api.music.apple.com, sí (204; probado el 2026-11-30 añadiendo y quitando un álbum).
     */
    @Throws(Throwable::class)
    suspend fun removeFromLibrary(type: String, id: String) {
        val libraryId = libraryId(type, id) ?: return
        val kind = ref(type, id).first.removePrefix("library-")
        call(HttpMethod.Delete, "/v1/me/library/$kind/$libraryId", host = WebApi, okMissing = true)
    }

    /**
     * ¿Está el artista (id de catálogo) en Favoritos? Los artistas no tienen valoración (`/v1/me/ratings/artists/…`
     * da 404): van por Favoritos, y el estado llega con `extend=inFavorites` (probado el 2026-12-01 con la cuenta real).
     */
    @Throws(Throwable::class)
    suspend fun artistFavorite(id: String): Boolean {
        val storefront = tokens(refresh = false).storefront.ifEmpty { "us" }
        val response = call(HttpMethod.Get, "/v1/catalog/$storefront/artists/$id?extend=inFavorites", okMissing = true) ?: return false
        return runCatching {
            CiderJson.parseToJsonElement(response.bodyAsText()).jsonObject["data"]!!.jsonArray[0]
                .jsonObject["attributes"]!!.jsonObject["inFavorites"]!!.jsonPrimitive.content == "true"
        }.getOrDefault(false)
    }

    /**
     * Marca o desmarca al artista como favorito. Añadir va por la API pública (`POST /v1/me/favorites`, 202); quitar
     * solo lo admite amp-api.music.apple.com (204; en api.music.apple.com, 400 "Insufficient Permissions").
     * Probado el 2026-12-01 marcando y desmarcando un artista.
     */
    @Throws(Throwable::class)
    suspend fun setArtistFavorite(id: String, favorite: Boolean) {
        if (favorite) call(HttpMethod.Post, "/v1/me/favorites?ids[artists]=$id")
        else call(HttpMethod.Delete, "/v1/me/favorites?ids[artists]=$id", host = WebApi, okMissing = true)
    }

    private suspend fun tokens(refresh: Boolean): MusicKitTokens = mutex.withLock {
        val current = tokens
        if (current != null && !refresh && fetchedAt.elapsedNow() < 6.hours) return current
        fetchTokens().also { tokens = it; fetchedAt = TimeSource.Monotonic.markNow() }
    }

    /** Hace la llamada; con [okMissing], un 404 devuelve null en vez de fallar. Reintenta una vez con credenciales nuevas. */
    private suspend fun call(
        method: HttpMethod, path: String, body: String? = null, okMissing: Boolean = false, host: String = AppleApi,
    ): HttpResponse? {
        repeat(2) { attempt ->
            val t = tokens(refresh = attempt > 0)
            val response = client.request(host + path) {
                this.method = method
                header("Authorization", "Bearer ${t.developerToken}")
                header("Music-User-Token", t.userToken)
                header("Origin", "https://music.apple.com")
                if (body != null) {
                    contentType(ContentType.Application.Json)
                    setBody(body)
                }
            }
            when {
                response.status.isSuccess() -> return response
                response.status.value == 404 && okMissing -> return null
                (response.status.value == 401 || response.status.value == 403) && attempt == 0 -> Unit
                else -> throw CiderException(response.status.value, "APPLE_${response.status.value}", response.bodyAsText().take(200))
            }
        }
        error("inalcanzable")
    }

    private companion object {
        const val AppleApi = "https://api.music.apple.com"
        const val WebApi = "https://amp-api.music.apple.com"

        /** Las canciones de playlists de la biblioteca llegan de Cider como `a.<id de catálogo>`. */
        fun ref(type: String, id: String): Pair<String, String> =
            if (id.startsWith("a.")) "songs" to id.removePrefix("a.") else type to id
    }
}
