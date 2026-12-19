package cider.remote

import cider.remote.model.AmItem
import cider.remote.model.AnimatedCover
import cider.remote.model.Artwork
import cider.remote.model.AmList
import cider.remote.model.ApiError
import cider.remote.model.AudioQuality
import cider.remote.model.ClientInfo
import cider.remote.model.Envelope
import cider.remote.model.Items
import cider.remote.model.LibraryAlbum
import cider.remote.model.LibraryArtist
import cider.remote.model.LibraryPlaylist
import cider.remote.model.LibrarySong
import cider.remote.model.NowPlayingStatus
import cider.remote.model.PlaybackSnapshot
import cider.remote.model.QueuePage
import cider.remote.model.QueuePosition
import cider.remote.model.RepeatMode
import cider.remote.model.SearchCategory
import cider.remote.model.SearchEnvelope
import cider.remote.model.SearchResults
import cider.remote.model.Track
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.plugins.timeout
import io.ktor.client.request.HttpRequestBuilder
import io.ktor.client.request.header
import io.ktor.client.request.parameter
import io.ktor.client.request.request
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.contentType
import io.ktor.http.isSuccess
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

class CiderException(
    val status: Int,
    val code: String,
    override val message: String,
) : Exception("$status $code: $message") {
    val isUnauthorized: Boolean get() = code == "UNAUTHORIZED_APP_TOKEN"
}

/** Página de resultados: elementos + total para seguir paginando. */
data class Page<T>(val items: List<T>, val offset: Int, val total: Int) {
    val hasMore: Boolean get() = offset + items.size < total
}

/** Cliente REST de `/api/v2`. Ver docs/api-v2.md. */
const val COMPANION_PORT = 10769

@kotlinx.serialization.Serializable
data class SpeakerMode(val bass: Boolean, val preset: String = "", val available: Boolean = false)

/** Volumen de salida de la computadora (servicio auxiliar del puente): 0–100, silencio y nombre de la salida. */
@kotlinx.serialization.Serializable
data class SystemVolume(val volume: Int, val muted: Boolean = false, val output: String = "")

class CiderApi(
    private val client: HttpClient,
    val endpoint: CiderEndpoint,
    private val token: String,
) {
    private val base = "${endpoint.httpBase}/api/v2"

    // --- Cliente ---
    @Throws(Throwable::class)
    suspend fun clientInfo(): ClientInfo = get("/client/info")

    /** Credenciales de MusicKit (permiso `account`). Sin el permiso, 403; en versiones de Cider sin la ruta, 404. */
    @Throws(Throwable::class)
    suspend fun musicKitTokens(): MusicKitTokens = get("/client/tokens")

    /** Escritura en la cuenta de Apple Music (favoritos, biblioteca) con las credenciales de [musicKitTokens]. */
    val account: AppleMusicAccount by lazy { AppleMusicAccount(client) { musicKitTokens() } }

    // --- Reproducción ---
    @Throws(Throwable::class)
    suspend fun playback(): PlaybackSnapshot = get("/playback")
    @Throws(Throwable::class)
    suspend fun nowPlaying(): Track = get("/playback/now-playing")
    @Throws(Throwable::class)
    suspend fun audioQuality(): AudioQuality = get("/playback/audio-quality")
    @Throws(Throwable::class)
    suspend fun play() = command(HttpMethod.Post, "/playback/play")
    @Throws(Throwable::class)
    suspend fun pause() = command(HttpMethod.Post, "/playback/pause")
    @Throws(Throwable::class)
    suspend fun toggle() = command(HttpMethod.Post, "/playback/toggle")
    @Throws(Throwable::class)
    suspend fun next() = command(HttpMethod.Post, "/playback/next")

    /** Con [force] salta a la anterior aunque la canción vaya avanzada. */
    @Throws(Throwable::class)
    suspend fun previous(force: Boolean = false) =
        command(HttpMethod.Post, "/playback/previous", buildJsonObject { if (force) put("force", true) })

    @Throws(Throwable::class)
    suspend fun seek(seconds: Double) =
        command(HttpMethod.Post, "/playback/seek", buildJsonObject { put("position", seconds.coerceAtLeast(0.0)) })

    @Throws(Throwable::class)
    suspend fun setRepeat(mode: RepeatMode) =
        command(HttpMethod.Put, "/playback/repeat", buildJsonObject { put("mode", mode.wire) })

    @Throws(Throwable::class)
    suspend fun setShuffle(enabled: Boolean) =
        command(HttpMethod.Put, "/playback/shuffle", buildJsonObject { put("enabled", enabled) })

    @Throws(Throwable::class)
    suspend fun setAutoplay(enabled: Boolean) =
        command(HttpMethod.Put, "/playback/autoplay", buildJsonObject { put("enabled", enabled) })

    /** Reproducción automática (∞): al acabar la cola, Cider sigue con música parecida. */
    @Throws(Throwable::class)
    suspend fun autoplay(): Boolean = get<JsonObject>("/playback/autoplay")["enabled"]?.jsonPrimitive?.content == "true"

    /** Reproduce un enlace de Apple Music (`https://music.apple.com/...`) tal cual. */
    @Throws(Throwable::class)
    suspend fun playUrl(url: String) = command(HttpMethod.Post, "/playback/play-url", buildJsonObject { put("url", url) })

    /** [type] estilo Apple Music: `songs`, `albums`, `playlists`, `library-songs`… */
    @Throws(Throwable::class)
    suspend fun playItem(type: String, id: String) =
        command(HttpMethod.Post, "/playback/play-item", typeId(type, id))

    @Throws(Throwable::class)
    suspend fun playCollection(type: String, id: String, shuffle: Boolean? = null) =
        command(HttpMethod.Post, "/playback/play-collection", buildJsonObject {
            put("type", type)
            put("id", id)
            if (shuffle != null) put("shuffle", shuffle)
        })

    // --- Cola ---
    @Throws(Throwable::class)
    suspend fun queue(offset: Int = 0, limit: Int = 50): Pair<QueuePage, Int> {
        val env: Envelope<QueuePage> = request(HttpMethod.Get, "/queue") {
            parameter("offset", offset)
            parameter("limit", limit)
        }.body()
        return env.data to (env.meta?.total ?: env.data.items.size)
    }

    @Throws(Throwable::class)
    suspend fun queuePosition(): QueuePosition = get("/queue/position")
    @Throws(Throwable::class)
    suspend fun queueJump(index: Int) = command(HttpMethod.Post, "/queue/jump", buildJsonObject { put("index", index) })
    @Throws(Throwable::class)
    suspend fun queueAddNext(type: String, id: String) = command(HttpMethod.Post, "/queue/add-next", typeId(type, id))
    @Throws(Throwable::class)
    suspend fun queueAddLater(type: String, id: String) = command(HttpMethod.Post, "/queue/add-later", typeId(type, id))
    @Throws(Throwable::class)
    suspend fun queueMove(from: Int, to: Int) = command(HttpMethod.Post, "/queue/move", buildJsonObject {
        put("from", from)
        put("to", to)
    })
    @Throws(Throwable::class)
    suspend fun queueRemove(index: Int) = command(HttpMethod.Delete, "/queue/items/$index")
    @Throws(Throwable::class)
    suspend fun queueClear() = command(HttpMethod.Delete, "/queue")

    // --- Playlists (rutas propias de Cider, con permiso library) ---
    /**
     * Añade canciones al final de una playlist de la biblioteca. Las del catálogo se
     * importan antes a la biblioteca (`allowLibraryImport`). Límite de Cider: 10 escrituras/min.
     */
    @Throws(Throwable::class)
    suspend fun playlistAddTracks(playlistId: String, tracks: List<Pair<String, String>>) =
        command(HttpMethod.Post, "/playlists/$playlistId/tracks", buildJsonObject {
            put("allowLibraryImport", true)
            putJsonArray("tracks") { tracks.forEach { (type, id) -> addJsonObject { put("type", type); put("id", id) } } }
        })

    /**
     * Crea una playlist en la biblioteca, con canciones opcionales (las del catálogo se importan).
     * Devuelve su id. Cider no deja borrar playlists: crear es definitivo.
     */
    @Throws(Throwable::class)
    suspend fun createPlaylist(name: String, tracks: List<Pair<String, String>> = emptyList()): String? {
        val body = buildJsonObject {
            put("name", name)
            if (tracks.isNotEmpty()) {
                put("allowLibraryImport", true)
                putJsonArray("tracks") { tracks.forEach { (type, id) -> addJsonObject { put("type", type); put("id", id) } } }
            }
        }
        val env: Envelope<JsonObject> = request(HttpMethod.Post, "/playlists") {
            contentType(ContentType.Application.Json)
            setBody(body)
        }.body()
        return env.data["id"]?.jsonPrimitive?.content
    }

    @Throws(Throwable::class)
    suspend fun renamePlaylist(id: String, name: String) =
        command(HttpMethod.Patch, "/playlists/$id", buildJsonObject { put("name", name) })

    // --- Audio ---
    /**
     * Ajustes de audio de Cider tal cual: `crossfade` ({enabled, durationSec 0–30, …}), `automix`
     * ({enabled, …}), `atmos` ({enabled, binaural, …}) y `listening-mode` ({mode: off|game|antifatigue}).
     */
    @Throws(Throwable::class)
    suspend fun audioSetting(name: String): JsonObject = get("/audio/$name")
    @Throws(Throwable::class)
    suspend fun setAudioSetting(name: String, body: JsonObject) = command(HttpMethod.Patch, "/audio/$name", body)
    @Throws(Throwable::class)
    suspend fun volume(): Double = get<JsonObject>("/audio/volume")["volume"]!!.jsonPrimitive.content.toDouble()
    @Throws(Throwable::class)
    suspend fun setVolume(volume: Double) =
        command(HttpMethod.Patch, "/audio/volume", buildJsonObject { put("volume", volume.coerceIn(0.0, 1.0)) })

    // --- Biblioteca ---
    @Throws(Throwable::class)
    suspend fun nowPlayingStatus(): NowPlayingStatus = get("/library/now-playing/status")
    @Throws(Throwable::class)
    suspend fun addNowPlayingToLibrary() = command(HttpMethod.Post, "/library/now-playing/add")
    @Throws(Throwable::class)
    suspend fun removeNowPlayingFromLibrary() = command(HttpMethod.Delete, "/library/now-playing")
    @Throws(Throwable::class)
    suspend fun love() = command(HttpMethod.Post, "/library/now-playing/love")
    @Throws(Throwable::class)
    suspend fun dislike() = command(HttpMethod.Post, "/library/now-playing/dislike")
    @Throws(Throwable::class)
    suspend fun clearRating() = command(HttpMethod.Delete, "/library/now-playing/rating")

    @Throws(Throwable::class)
    suspend fun playlists(offset: Int = 0, limit: Int = 50): Page<LibraryPlaylist> = page("/library/playlists", offset, limit)
    @Throws(Throwable::class)
    suspend fun playlistSongs(id: String, offset: Int = 0, limit: Int = 50): Page<LibrarySong> =
        page("/library/playlists/$id/songs", offset, limit)
    @Throws(Throwable::class)
    suspend fun albums(offset: Int = 0, limit: Int = 50): Page<LibraryAlbum> = page("/library/albums", offset, limit)
    @Throws(Throwable::class)
    suspend fun albumSongs(id: String, offset: Int = 0, limit: Int = 50): Page<LibrarySong> =
        page("/library/albums/$id/songs", offset, limit)
    @Throws(Throwable::class)
    suspend fun artists(offset: Int = 0, limit: Int = 50): Page<LibraryArtist> = page("/library/artists", offset, limit)
    @Throws(Throwable::class)
    suspend fun artistAlbums(id: String, offset: Int = 0, limit: Int = 50): Page<LibraryAlbum> =
        page("/library/artists/$id/albums", offset, limit)
    @Throws(Throwable::class)
    suspend fun songs(offset: Int = 0, limit: Int = 50): Page<LibrarySong> = page("/library/songs", offset, limit)

    // --- Letras (proxy de Apple Music, scope library) ---
    /** [catalogId] = `playParams.id` de la pista. Devuelve null si no tiene letra. */
    @Throws(Throwable::class)
    suspend fun lyrics(catalogId: String, syllable: Boolean = false): Lyrics? {
        val kind = if (syllable) "syllable-lyrics" else "lyrics"
        val response = try {
            request(HttpMethod.Get, "/amapi/raw/v1/catalog/\$STOREFRONT/songs/$catalogId/$kind")
        } catch (e: CiderException) {
            if (e.code == "AMAPI_ERROR" && e.status == 404) return null
            throw e
        }
        val root = CiderJson.parseToJsonElement(response.bodyAsText()).jsonObject
        val ttml = root["data"]?.jsonObject?.get("data")?.jsonArray?.firstOrNull()
            ?.jsonObject?.get("attributes")?.jsonObject?.get("ttml")?.jsonPrimitive?.content
            ?: return null
        return TtmlParser.parse(ttml)
    }

    // --- Apple Music (proxy, scope library) ---
    /**
     * Álbumes y playlists añadidos hace poco a la biblioteca, de 10 en 10 como mucho. Apple da
     * hasta 150 (15 páginas): los más antiguos ya no salen, igual que en su app.
     */
    @Throws(Throwable::class)
    suspend fun recentlyAdded(limit: Int = 10, offset: Int = 0): List<AmItem> =
        amapiRaw("v1/me/library/recently-added?limit=${limit.coerceIn(1, 10)}&offset=$offset")

    /** Elementos fijados ("pins") de la biblioteca, con la foto del catálogo para artistas. */
    @Throws(Throwable::class)
    suspend fun libraryPins(): List<AmItem> = amapiRaw("v1/me/library/pins?include=catalog")

    /** Artista con foto: de la biblioteca (`r.…`, foto del catálogo) o del catálogo. */
    @Throws(Throwable::class)
    suspend fun artistInfo(id: String, catalog: Boolean): AmItem? =
        if (catalog) amapiRaw("v1/catalog/\$STOREFRONT/artists/$id").firstOrNull()
        else amapiRaw("v1/me/library/artists/$id?include=catalog").firstOrNull()

    /** Artistas de la biblioteca con foto del catálogo (orden alfabético, máx. 100 por página). */
    @Throws(Throwable::class)
    suspend fun libraryArtistsWithArt(offset: Int, limit: Int = 100): List<AmItem> =
        amapiRaw("v1/me/library/artists?include=catalog&limit=${limit.coerceIn(1, 100)}&offset=$offset")

    /**
     * Portada animada de un álbum o playlist. [kind] como en las rutas: `albums`,
     * `playlists`, `library-albums`, `library-playlists`. Null si no tiene.
     */
    @Throws(Throwable::class)
    suspend fun animatedCover(kind: String, id: String): AnimatedCover? {
        val path = if (kind.startsWith("library-")) "v1/me/library/${kind.removePrefix("library-")}/$id/catalog?extend=editorialVideo"
        else "v1/catalog/\$STOREFRONT/$kind/$id?extend=editorialVideo"
        return editorialVideo(path)
    }

    /** Portada animada del álbum de una canción del catálogo. */
    @Throws(Throwable::class)
    suspend fun animatedCoverForSong(catalogSongId: String): AnimatedCover? =
        editorialVideo("v1/catalog/\$STOREFRONT/songs/$catalogSongId/albums?extend=editorialVideo")

    private suspend fun editorialVideo(path: String): AnimatedCover? {
        val root = CiderJson.parseToJsonElement(request(HttpMethod.Get, "/amapi/raw/$path").bodyAsText()).jsonObject
        val item = root["data"]?.jsonObject?.get("data")?.jsonArray?.firstOrNull()?.jsonObject ?: return null
        return coverOf(item)
    }

    /**
     * Portada animada y datos de catálogo de varios álbumes o playlists de la biblioteca de una vez
     * ([kind] `albums` o `playlists`; hasta 100 ids): `v1/me/library/{kind}?ids=…&include=catalog`. Sirve
     * para saber antes de abrirlos si tienen vídeo (las estanterías de Inicio no lo traen para los de la
     * biblioteca). Clave: id de la biblioteca.
     */
    @Throws(Throwable::class)
    suspend fun libraryCovers(kind: String, ids: List<String>): Map<String, AnimatedCover> {
        if (ids.isEmpty()) return emptyMap()
        val path = "v1/me/library/$kind?ids=${ids.take(100).joinToString(",")}&include=catalog&extend=editorialVideo"
        val root = CiderJson.parseToJsonElement(request(HttpMethod.Get, "/amapi/raw/$path").bodyAsText()).jsonObject
        return root["data"]?.jsonObject?.get("data")?.jsonArray.orEmpty().mapNotNull { e ->
            val o = e.jsonObject
            val id = o["id"]?.jsonPrimitive?.content ?: return@mapNotNull null
            val catalog = (o["relationships"]?.jsonObject?.get("catalog")?.jsonObject?.get("data") as? kotlinx.serialization.json.JsonArray)
                ?.firstOrNull()?.jsonObject ?: return@mapNotNull null
            coverOf(catalog)?.let { id to it }
        }.toMap()
    }

    private fun coverOf(item: kotlinx.serialization.json.JsonObject): AnimatedCover? {
        val attributes = item["attributes"]?.jsonObject ?: return null
        val video = attributes["editorialVideo"]?.jsonObject
        // La primera variante que traiga vídeo; su `previewFrame` es un fotograma fijo de ese mismo vídeo.
        fun pick(vararg keys: String) = keys.firstNotNullOfOrNull { key ->
            video?.get(key)?.jsonObject?.takeIf { it["video"]?.jsonPrimitive?.content != null }
        }
        val square = pick("motionDetailSquare", "motionSquareVideo1x1")
        val tall = pick("motionDetailTall", "motionTallVideo3x4")
        val cover = AnimatedCover(
            square = square?.get("video")?.jsonPrimitive?.content,
            tall = tall?.get("video")?.jsonPrimitive?.content,
            bgColor = attributes["artwork"]?.jsonObject?.get("bgColor")?.jsonPrimitive?.content,
            tallPreview = (tall?.get("previewFrame") as? kotlinx.serialization.json.JsonObject)
                ?.get("url")?.jsonPrimitive?.content?.let { Artwork(url = it) },
            squarePreview = (square?.get("previewFrame") as? kotlinx.serialization.json.JsonObject)
                ?.get("url")?.jsonPrimitive?.content?.let { Artwork(url = it) },
            catalogId = item["id"]?.jsonPrimitive?.content,
            trackCount = attributes["trackCount"]?.jsonPrimitive?.content?.toIntOrNull(),
            genre = (attributes["genreNames"] as? kotlinx.serialization.json.JsonArray)?.firstOrNull()?.jsonPrimitive?.content,
            releaseYear = attributes["releaseDate"]?.jsonPrimitive?.content?.take(4),
            audioTraits = (attributes["audioTraits"] as? kotlinx.serialization.json.JsonArray)?.mapNotNull { it.jsonPrimitive.content }.orEmpty(),
            lastModified = attributes["lastModifiedDate"]?.jsonPrimitive?.content,
        )
        return cover.takeIf { it.square != null || it.tall != null || it.bgColor != null || it.catalogId != null }
    }

    /** Categorías de la portada de búsqueda (las de Apple Music: Radio, Dance, Éxitos…). */
    @Throws(Throwable::class)
    suspend fun searchCategories(): List<SearchCategory> {
        val path = "v1/recommendations/\$STOREFRONT?extend=editorialArtwork" +
            "&types=editorial-items,apple-curators,activities&name=search-landing"
        val root = CiderJson.parseToJsonElement(request(HttpMethod.Get, "/amapi/raw/$path").bodyAsText()).jsonObject
        val groups = root["data"]?.jsonObject?.get("data")?.jsonArray.orEmpty()
        return groups.flatMap { g ->
            g.jsonObject["relationships"]?.jsonObject?.get("contents")?.jsonObject?.get("data")?.jsonArray.orEmpty()
        }.mapNotNull { item ->
            val o = item.jsonObject
            if (o["type"]?.jsonPrimitive?.content != "apple-curators") return@mapNotNull null
            val a = o["attributes"]?.jsonObject ?: return@mapNotNull null
            val cover = a["editorialArtwork"]?.jsonObject?.get("subscriptionCover")?.jsonObject
            SearchCategory(
                id = o["id"]?.jsonPrimitive?.content ?: return@mapNotNull null,
                name = (a["shortName"] ?: a["name"])?.jsonPrimitive?.content ?: return@mapNotNull null,
                imageUrl = cover?.get("url")?.jsonPrimitive?.content
                    ?.replace("{w}", "1520")?.replace("{h}", "380")?.replace("{f}", "jpg"),
                bgColor = cover?.get("bgColor")?.jsonPrimitive?.content,
            )
        }.distinctBy { it.id }
    }

    /** Playlists de una categoría (curador de Apple Music). */
    @Throws(Throwable::class)
    suspend fun curatorPlaylists(id: String): List<AmItem> =
        amapiRaw("v1/catalog/\$STOREFRONT/apple-curators/$id/playlists?limit=25")

    /** Álbumes de un artista del catálogo. */
    @Throws(Throwable::class)
    suspend fun catalogArtistAlbums(artistId: String): List<AmItem> =
        amapiRaw("v1/catalog/\$STOREFRONT/artists/$artistId/albums?limit=50")

    /** Canciones de un álbum o playlist del catálogo (`albums` / `playlists`). */
    /** Un elemento del catálogo (`albums`, `playlists`, `artists`, `songs`…) con sus atributos. */
    @Throws(Throwable::class)
    suspend fun catalogItem(type: String, id: String): AmItem? = amapiRaw("v1/catalog/\$STOREFRONT/$type/$id").firstOrNull()

    @Throws(Throwable::class)
    suspend fun catalogTracks(type: String, id: String): List<AmItem> =
        amapiRaw("v1/catalog/\$STOREFRONT/$type/$id/tracks?limit=100")

    /**
     * Rasgos de audio de una playlist del catálogo: Apple no los da para la playlist, así que se juntan
     * los de sus primeras 100 canciones (Apple Music muestra "Dolby Atmos" o "Hi-Res Lossless" con que
     * alguna los tenga: en Replay 2026, 73 de 100 en Atmos y 11 en Hi-Res, y enseña los dos).
     */
    @Throws(Throwable::class)
    suspend fun playlistAudioTraits(catalogId: String): List<String> =
        catalogTracks("playlists", catalogId).flatMap { it.attributes?.audioTraits.orEmpty() }.distinct()

    /**
     * Ids de las canciones de un álbum o playlist de la biblioteca (`albums` / `playlists`) que
     * no se pueden reproducir (sin `playParams`, p. ej. aún no publicadas). Las rutas
     * `/library/…/songs` de Cider no traen ese dato; Apple sí, con los mismos ids.
     */
    @Throws(Throwable::class)
    suspend fun libraryUnplayable(type: String, id: String, max: Int = 1000): Set<String> {
        val out = mutableSetOf<String>()
        var offset = 0
        while (offset < max) {
            val page = amapiRaw("v1/me/library/$type/$id/tracks?limit=100&offset=$offset")
            page.filter { it.attributes?.playParams == null }.mapTo(out) { it.id }
            if (page.size < 100) break
            offset += page.size
        }
        return out
    }

    @Throws(Throwable::class)
    suspend fun search(term: String, limit: Int = 10): SearchResults {
        val env: Envelope<SearchEnvelope> = request(HttpMethod.Get, "/amapi/search") {
            parameter("term", term)
            parameter("types", "songs,albums,artists,playlists")
            parameter("limit", limit.coerceIn(1, 25))
        }.body()
        return env.data.results
    }

    /** Respuesta cruda del proxy de Apple Music, para formas que no encajan en [AmItem]. */
    @Throws(Throwable::class)
    suspend fun rawGet(path: String): String = request(HttpMethod.Get, "/amapi/raw/$path").bodyAsText()

    private suspend fun amapiRaw(path: String): List<AmItem> =
        request(HttpMethod.Get, "/amapi/raw/$path").body<Envelope<AmList>>().data.data

    // --- Servicio auxiliar del PC (puente/companion.py, puerto 10769) ---
    /** Modo bocina de EasyEffects: presets "Bocina" (graves) y "Normal". Null si el servicio no está. */
    @Throws(Throwable::class)
    suspend fun speakerMode(): SpeakerMode? = runCatching {
        companion(HttpMethod.Get, "easyeffects").body<SpeakerMode>()
    }.getOrNull()

    @Throws(Throwable::class)
    suspend fun setSpeakerBass(on: Boolean): SpeakerMode =
        companion(HttpMethod.Post, "easyeffects", buildJsonObject { put("bass", on) }).body()

    /**
     * Volumen de la computadora. Lanza la excepción si el servicio no responde o no lo tiene (puente de Windows o
     * macOS, o un servicio anterior a la 1.8.0, que da 404).
     */
    @Throws(Throwable::class)
    suspend fun systemVolume(): SystemVolume =
        companion(HttpMethod.Get, "system-volume", timeoutMs = 4_000).body()

    /** Cambia el volumen (0–100) o el silencio de la computadora; mover el volumen quita el silencio. */
    @Throws(Throwable::class)
    suspend fun setSystemVolume(volume: Int? = null, muted: Boolean? = null): SystemVolume =
        companion(HttpMethod.Post, "system-volume", buildJsonObject {
            volume?.let { put("volume", it.coerceIn(0, 100)) }
            muted?.let { put("muted", it) }
        }, timeoutMs = 4_000).body()

    private suspend fun companion(method: HttpMethod, path: String, body: JsonObject? = null, timeoutMs: Long = 30_000): HttpResponse {
        val response = client.request("http://${endpoint.host}:$COMPANION_PORT/$path") {
            this.method = method
            header("apptoken", token)
            if (body != null) {
                contentType(ContentType.Application.Json)
                setBody(body)
            }
            // Cada orden de EasyEffects arranca su CLI por Flatpak: tarda 1-2 s.
            timeout { requestTimeoutMillis = timeoutMs }
        }
        if (!response.status.isSuccess()) throw response.toCiderException()
        return response
    }

    // --- Internos ---
    private suspend inline fun <reified T> get(path: String): T =
        request(HttpMethod.Get, path).body<Envelope<T>>().data

    private suspend inline fun <reified T> page(path: String, offset: Int, limit: Int): Page<T> {
        val env: Envelope<Items<T>> = request(HttpMethod.Get, path) {
            parameter("offset", offset)
            parameter("limit", limit)
        }.body()
        return Page(env.data.items, offset, env.meta?.total ?: env.data.items.size)
    }

    private suspend fun command(method: HttpMethod, path: String, body: JsonObject? = null) {
        request(method, path) {
            if (body != null) {
                contentType(ContentType.Application.Json)
                setBody(body)
            }
        }
    }

    private suspend fun request(
        method: HttpMethod,
        path: String,
        block: HttpRequestBuilder.() -> Unit = {},
    ): HttpResponse {
        val response = client.request(base + path) {
            this.method = method
            header(HttpHeaders.Host, CiderEndpoint.LOOPBACK_HOST) // Cider 4.1: ver LOOPBACK_HOST
            header("apptoken", token)
            block()
        }
        if (!response.status.isSuccess()) throw response.toCiderException()
        return response
    }

    private fun typeId(type: String, id: String) = buildJsonObject {
        put("type", type)
        put("id", id)
    }
}

internal val RepeatMode.wire: String
    get() = when (this) {
        RepeatMode.None -> "none"
        RepeatMode.One -> "one"
        RepeatMode.All -> "all"
    }

/** Cider usa dos formatos: `{error:{code,message}}` y `{error:"CODIGO"}`. */
internal suspend fun HttpResponse.toCiderException(): CiderException {
    val text = runCatching { bodyAsText() }.getOrDefault("")
    val error = runCatching { CiderJson.parseToJsonElement(text).jsonObject["error"] }.getOrNull()
    return when (error) {
        is JsonPrimitive -> CiderException(status.value, error.content, error.content)
        is JsonObject -> {
            val e = CiderJson.decodeFromJsonElement(ApiError.serializer(), error)
            CiderException(status.value, e.code, e.message)
        }
        else -> CiderException(status.value, "HTTP_${status.value}", text.take(200))
    }
}
