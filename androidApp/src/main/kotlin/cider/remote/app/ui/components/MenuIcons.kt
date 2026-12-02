package cider.remote.app.ui.components

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/**
 * Iconos de los menús: de trazo fino y uniforme, como los de los menús de iOS (pedido por el usuario con una
 * captura de un menú de iOS 26; los de Material mezclaban rellenos y trazos de 2 dp). Son los de Lucide
 * (licencia ISC, docs/licencias/Lucide-ISC.txt) con el trazo adelgazado de 2 a [Stroke] sobre su cuadrícula
 * de 24. Se tiñen con el color del texto de la fila.
 */
object MenuIcons {
    private const val Stroke = 1.5f

    private fun icon(name: String, vararg paths: String): ImageVector =
        ImageVector.Builder(name = name, defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
            for (d in paths) addPath(
                pathData = addPathNodes(d), fill = null, stroke = SolidColor(Color.Black), strokeLineWidth = Stroke,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            )
        }.build()

    /** Lucide «play». */
    val Play: ImageVector by lazy { icon("Play", "M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z") }

    /** Lucide «list-start». */
    val PlayNext: ImageVector by lazy { icon("PlayNext", "M3 5h6", "M3 12h13", "M3 19h13", "m16 8-3-3 3-3", "M21 19V7a2 2 0 0 0-2-2h-6") }

    /** Lucide «list-end». */
    val PlayLast: ImageVector by lazy { icon("PlayLast", "M16 5H3", "M16 12H3", "M9 19H3", "m16 16-3 3 3 3", "M21 5v12a2 2 0 0 1-2 2h-6") }

    /** Lucide «list-plus». */
    val AddToPlaylist: ImageVector by lazy { icon("AddToPlaylist", "M16 5H3", "M11 12H3", "M16 19H3", "M18 9v6", "M21 12h-6") }

    /** Lucide «share». */
    val Share: ImageVector by lazy { icon("Share", "M12 2v13", "m16 6-4-4-4 4", "M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8") }

    /** Lucide «disc-3». */
    val Album: ImageVector by lazy { icon("Album", "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0", "M6 12c0-1.7.7-3.2 1.8-4.2", "M10 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", "M18 12c0 1.7-.7 3.2-1.8 4.2") }

    /** Lucide «mic-vocal». */
    val Artist: ImageVector by lazy { icon("Artist", "m11 7.601-5.994 8.19a1 1 0 0 0 .1 1.298l.817.818a1 1 0 0 0 1.314.087L15.09 12", "M16.5 21.174C15.5 20.5 14.372 20 13 20c-2.058 0-3.928 2.356-6 2-2.072-.356-2.775-3.369-1.5-4.5", "M11 7a5 5 0 1 0 10 0a5 5 0 1 0 -10 0") }

    /** Lucide «plus». */
    val Add: ImageVector by lazy { icon("Add", "M5 12h14", "M12 5v14") }

    /** Lucide «pencil». */
    val Edit: ImageVector by lazy { icon("Edit", "M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z", "m15 5 4 4") }

    /** Lucide «link». */
    val Link: ImageVector by lazy { icon("Link", "M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71", "M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71") }

    /** Lucide «search». */
    val Search: ImageVector by lazy { icon("Search", "m21 21-4.34-4.34", "M3 11a8 8 0 1 0 16 0a8 8 0 1 0 -16 0") }

    /** Lucide «square-pen». */
    val Address: ImageVector by lazy { icon("Address", "M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7", "M18.375 2.625a1 1 0 0 1 3 3l-9.013 9.014a2 2 0 0 1-.853.505l-2.873.84a.5.5 0 0 1-.62-.62l.84-2.873a2 2 0 0 1 .506-.852z") }

    /** Lucide «unlink». */
    val Unlink: ImageVector by lazy { icon("Unlink", "m18.84 12.25 1.72-1.71h-.02a5.004 5.004 0 0 0-.12-7.07 5.006 5.006 0 0 0-6.95 0l-1.72 1.71", "m5.17 11.75-1.71 1.71a5.004 5.004 0 0 0 .12 7.07 5.006 5.006 0 0 0 6.95 0l1.71-1.71", "M8 2L8 5", "M2 8L5 8", "M16 19L16 22", "M19 16L22 16") }

    /** Bandeja con flecha hacia abajo (actualizar), dibujada con el trazo de Lucide a partir de la referencia del usuario. */
    val Update: ImageVector by lazy { icon("Update", "M12 3v12", "m7 10 5 5 5-5", "M4 14v3a3 3 0 0 0 3 3h10a3 3 0 0 0 3-3v-3") }

    /** Lucide «gauge». */
    val Performance: ImageVector by lazy { icon("Performance", "m12 14 4-4", "M3.34 19a10 10 0 1 1 17.32 0") }

    /** Lucide «info». */
    val Info: ImageVector by lazy { icon("Info", "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0", "M12 16v-4", "M12 8h.01") }

    /** Lucide «star». */
    val Star: ImageVector by lazy { icon("Star", "M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z") }

    /** Lucide «star-off». */
    val StarOff: ImageVector by lazy { icon("StarOff", "m10.344 4.688 1.181-2.393a.53.53 0 0 1 .95 0l2.31 4.679a2.12 2.12 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.237 3.152", "m17.945 17.945.43 2.505a.53.53 0 0 1-.771.56l-4.618-2.428a2.12 2.12 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.12 2.12 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a8 8 0 0 0 .4-.099", "m2 2 20 20") }

    /** Lucide «trash-2». */
    /** Lucide `circle-plus`. */
    val AddToLibrary: ImageVector by lazy { icon("AddToLibrary", "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0", "M8 12h8", "M12 8v8") }

    /** Lucide `thumbs-down`. */
    val ThumbsDown: ImageVector by lazy { icon("ThumbsDown", "M17 14V2", "M9 18.12 10 14H4.17a2 2 0 0 1-1.92-2.56l2.33-8A2 2 0 0 1 6.5 2H20a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-2.76a2 2 0 0 0-1.79 1.11L12 22a3.13 3.13 0 0 1-3-3.88Z") }

    val Trash: ImageVector by lazy { icon("Trash", "M10 11v6", "M14 11v6", "M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6", "M3 6h18", "M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2") }

    /** Lucide «shuffle». */
    val Shuffle: ImageVector by lazy { icon("Shuffle", "m18 14 4 4-4 4", "m18 2 4 4-4 4", "M2 18h1.973a4 4 0 0 0 3.3-1.7l5.454-8.6a4 4 0 0 1 3.3-1.7H22", "M2 6h1.972a4 4 0 0 1 3.6 2.2", "M22 18h-6.041a4 4 0 0 1-3.3-1.8l-.359-.45") }

    /** Lucide «moon». */
    val Sleep: ImageVector by lazy { icon("Sleep", "M20.985 12.486a9 9 0 1 1-9.473-9.472c.405-.022.617.46.402.803a6 6 0 0 0 8.268 8.268c.344-.215.825-.004.803.401") }

    /** Lucide «laptop». */
    val Laptop: ImageVector by lazy { icon("Laptop", "M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7a2 2 0 0 1 2-2z", "M20.054 15.987H3.946") }

}

/**
 * Iconos de la hoja de conexión (pedido del usuario el 2026-12-02: que no parezcan de Android; en iOS la misma hoja
 * usa SF Symbols). Lucide como en los menús: [hero] con su trazo de 2 para el icono grande de 40 dp (a 1,5 se veía
 * débil) y [row] a 1,5 para las filas de acciones. Donde Lucide no tiene el icono se dibuja al estilo de SF Symbols.
 */
object ConnectionIcons {
    private fun icon(name: String, stroke: Float, paths: List<String>, slash: Boolean = false): ImageVector =
        ImageVector.Builder(name = name, defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
            fun path(d: String) = addPath(
                pathData = addPathNodes(d), fill = null, stroke = SolidColor(Color.Black), strokeLineWidth = stroke,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            )
            if (slash) {
                // Como los tachados de SF Symbols: la barra deja un hueco en el dibujo de debajo. El recorte quita la
                // franja |y − x| < 2,6 (≈ 1,8 a cada lado en perpendicular: medio trazo + 0,8 de hueco; con 3,4 se
                // comía media nota).
                addGroup(clipPathData = addPathNodes("M2.6 0H24V21.4Z M0 2.6V24H21.4Z"))
                paths.forEach(::path)
                clearGroup()
                path("m2 2 20 20")
            } else paths.forEach(::path)
        }.build()

    private val wifiOff = listOf("M12 20h.01", "M8.5 16.429a5 5 0 0 1 7 0", "M5 12.859a10 10 0 0 1 5.17-2.69", "M19 12.859a10 10 0 0 0-2.007-1.523", "M2 8.82a15 15 0 0 1 4.177-2.643", "M22 8.82a15 15 0 0 0-11.288-3.764", "m2 2 20 20")
    private val unplug = listOf("m19 5 3-3", "m2 22 3-3", "M6.3 20.3a2.4 2.4 0 0 0 3.4 0L12 18l-6-6-2.3 2.3a2.4 2.4 0 0 0 0 3.4Z", "M7.5 13.5 10 11", "M10.5 16.5 13 14", "m12 6 6 6 2.3-2.3a2.4 2.4 0 0 0 0-3.4l-2.6-2.6a2.4 2.4 0 0 0-3.4 0Z")
    private val laptop = listOf("M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7a2 2 0 0 1 2-2z", "M20.054 15.987H3.946")
    /** Lucide «music-2»: una sola nota, como `music.note` (la de dos notas quedaba cortada por la barra). */
    private val music = listOf("m19 6-5.2-3.9a.5.5 0 0 0-.8.4V18", "M5 18a4 4 0 1 0 8 0a4 4 0 1 0 -8 0")
    private val keyRound = listOf("M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z", "M16 7.5a.5.5 0 1 0 1 0a.5.5 0 1 0 -1 0")
    private val circleCheck = listOf("M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0", "m9 12 2 2 4-4")

    /** Lucide «wifi-off» (SF `wifi.slash`). */
    val NoNetwork by lazy { icon("NoNetwork", 2f, wifiOff) }
    /** Lucide «unplug» (SF `cable.connector`): el puente. */
    val Bridge by lazy { icon("Bridge", 2f, unplug) }
    /** Lucide «laptop», el mismo equipo que la hoja de reproducción (SF `desktopcomputer` en iOS). */
    val Computer by lazy { icon("Computer", 2f, laptop) }
    /** Lucide no tiene «music-off»: su «music-2» con barra y hueco, al estilo de SF `music.note.slash`. */
    val CiderClosed by lazy { icon("CiderClosed", 2f, music, slash = true) }
    /** Lucide «key-round» (SF `key.fill`). */
    val Key by lazy { icon("Key", 2f, keyRound) }
    /** Lucide «circle-check» (SF `checkmark.circle`). */
    val Working by lazy { icon("Working", 2f, circleCheck) }

    /** Filas de acciones, a 1,5 como los menús. */
    val RowWifi by lazy { icon("RowWifi", 1.5f, listOf("M12 20h.01", "M2 8.82a15 15 0 0 1 20 0", "M5 12.859a10 10 0 0 1 14 0", "M8.5 16.429a5 5 0 0 1 7 0")) }
    val RowPlug by lazy { icon("RowPlug", 1.5f, listOf("M12 22v-5", "M15 8V2", "M17 8a1 1 0 0 1 1 1v4a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V9a1 1 0 0 1 1-1z", "M9 8V2")) }
    val RowKey by lazy { icon("RowKey", 1.5f, keyRound) }
    val RowRefresh by lazy { icon("RowRefresh", 1.5f, listOf("M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8", "M21 3v5h-5", "M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16", "M8 16H3v5")) }
    /** Lucide «sparkles» y «gauge» a trazo 2: icono grande del diálogo de rendimiento (modo completo / rendimiento). */
    val LookFull by lazy { icon("LookFull", 2f, listOf("M11.017 2.814a1 1 0 0 1 1.966 0l1.051 5.558a2 2 0 0 0 1.594 1.594l5.558 1.051a1 1 0 0 1 0 1.966l-5.558 1.051a2 2 0 0 0-1.594 1.594l-1.051 5.558a1 1 0 0 1-1.966 0l-1.051-5.558a2 2 0 0 0-1.594-1.594l-5.558-1.051a1 1 0 0 1 0-1.966l5.558-1.051a2 2 0 0 0 1.594-1.594z", "M20 2v4", "M22 4h-4", "M2 20a2 2 0 1 0 4 0a2 2 0 1 0 -4 0")) }
    val LookPerformance by lazy { icon("LookPerformance", 2f, listOf("m12 14 4-4", "M3.34 19a10 10 0 1 1 17.32 0")) }
    /** Lo mismo a trazo 1,5 para las filas, y «check» para la elegida. */
    val RowLookFull by lazy { icon("RowLookFull", 1.5f, listOf("M11.017 2.814a1 1 0 0 1 1.966 0l1.051 5.558a2 2 0 0 0 1.594 1.594l5.558 1.051a1 1 0 0 1 0 1.966l-5.558 1.051a2 2 0 0 0-1.594 1.594l-1.051 5.558a1 1 0 0 1-1.966 0l-1.051-5.558a2 2 0 0 0-1.594-1.594l-5.558-1.051a1 1 0 0 1 0-1.966l5.558-1.051a2 2 0 0 0 1.594-1.594z", "M20 2v4", "M22 4h-4", "M2 20a2 2 0 1 0 4 0a2 2 0 1 0 -4 0")) }
    val RowLookPerformance by lazy { icon("RowLookPerformance", 1.5f, listOf("m12 14 4-4", "M3.34 19a10 10 0 1 1 17.32 0")) }
    val Check by lazy { icon("Check", 2f, listOf("M20 6 9 17l-5-5")) }

    /** Errores de carga (gris, a trazo 1,5 como los estados vacíos de Apple): wifi tachado y «triangle-alert». */
    val LoadOffline by lazy { icon("LoadOffline", 1.5f, wifiOff) }
    val LoadFailed by lazy { icon("LoadFailed", 1.5f, listOf("m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3", "M12 9v4", "M12 17h.01")) }

    /** Lucide «circle»: paso sin comprobar (antes el anillo grueso de Material). */
    val Unknown by lazy { icon("Unknown", 1.5f, listOf("M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0")) }
}
