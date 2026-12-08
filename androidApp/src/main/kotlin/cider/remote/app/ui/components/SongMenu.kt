package cider.remote.app.ui.components

import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.shapes.RoundedRectangle
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.automirrored.rounded.PlaylistPlay
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.HorizontalDivider
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.alpha
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.ColumnScope
import cider.remote.CiderRemote
import cider.remote.SongLinks
import cider.remote.app.R
import cider.remote.app.ui.Apple
import cider.remote.app.ui.AppleIcons
import cider.remote.app.ui.LocalOpenRoute
import cider.remote.app.ui.home.toRoute
import cider.remote.model.LibraryPlaylist
import cider.remote.songLinks
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap

/** Álbum, artista y enlace por canción, para no consultar cada vez que se abre el menú. */
private val linksCache = ConcurrentHashMap<String, SongLinks>()

/** Álbum, artista y enlace de la canción [id], consultados al abrir el menú ([expanded]) y guardados en caché. */
@Composable
fun rememberSongLinks(remote: CiderRemote, id: String?, expanded: Boolean): SongLinks? {
    val links by produceState(id?.let { linksCache[it] }, expanded, id) {
        // El valor inicial solo se usa la primera vez: al cambiar de canción (el menú del miniplayer y el «…» de la
        // hoja siguen compuestos) se quedaba el álbum de la anterior e «Ir al álbum» abría ese.
        value = id?.let { linksCache[it] }
        if (expanded && value == null && id != null) value = runCatching { remote.api.songLinks(id) }.getOrNull()?.also { linksCache[id] = it }
    }
    return links
}

/**
 * Menú de canción como el de Apple Music en iOS 27: fila de acciones rápidas
 * (reproducir, a continuación, compartir) y lista con añadir a playlist, al final de la
 * cola, ir al álbum e ir al artista; con el permiso `account`, también añadir a la biblioteca, favorito y
 * "sugerir menos" ([AccountRows]). Crear emisora y créditos no aparecen.
 */
@Composable
fun SongMenu(
    remote: CiderRemote, expanded: Boolean, onDismiss: () -> Unit, type: String, id: String, preview: SongPreview? = null,
    /** La canción que suena (mantener pulsado el miniplayer, iOS 27): sin «Reproducir» ni acciones de la cola. */
    nowPlaying: Boolean = false,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val open = LocalOpenRoute.current
    var picking by remember { mutableStateOf(false) }
    // "Nueva playlist…" desde "Añadir a playlist": se crea ya con esta canción.
    var creating by remember { mutableStateOf(false) }
    if (creating) PlaylistNameDialog(
        title = stringResource(R.string.playlist_new_title), initial = "", confirm = stringResource(R.string.action_create),
        onDismiss = { creating = false },
    ) { name ->
        creating = false
        scope.launch {
            val ok = runCatching { remote.api.createPlaylist(name, listOf(type to id)) }.isSuccess
            Toast.makeText(
                context, if (ok) context.getString(R.string.playlist_added, name) else context.getString(R.string.playlist_add_failed),
                Toast.LENGTH_SHORT,
            ).show()
        }
    }
    var playlists by remember { mutableStateOf<List<LibraryPlaylist>?>(null) }
    // Una consulta al abrir el menú; sirve para compartir y para ir al álbum o al artista.
    val links = rememberSongLinks(remote, id, expanded)
    LaunchedEffect(expanded) { if (!expanded) picking = false }
    fun run(block: suspend () -> Unit) { onDismiss(); scope.launch { runCatching { block() } } }

    val header: (@Composable () -> Unit)? = preview?.let { p ->
        { SongPreviewCard(p, albumName = p.album ?: links?.album?.name) }
    }
    // El enlace, el álbum y el artista llegan con una consulta: Compartir, Ir al álbum e Ir al artista están desde el
    // principio, atenuados y sin nombre, y se rellenan al llegar; si no, el menú crecía de golpe ya abierto (lo vio
    // el usuario, que propuso esto en vez de esperar). Lo mismo el álbum de la tarjeta.
    // La valoración también se pide al pulsar (no al aparecer el menú), para que la estrella salga ya bien.
    val account = AccountGate.access == cider.remote.AccountAccess.Granted
    val ratedId = remember { arrayOf<String?>(null) }
    val rating by produceState<cider.remote.Rating?>(null, expanded, id, account) {
        // Otra canción (el menú del miniplayer sigue compuesto): no enseñar la valoración de la anterior.
        if (ratedId[0] != id) { value = null; ratedId[0] = id }
        if (expanded && account) value = runCatching { remote.api.account.rating(type, id) }.getOrNull()
    }
    // Con tarjeta, el ancho de los menús contextuales de iOS (250 pt en las capturas).
    GlassMenu(expanded, onDismiss, width = if (header != null) 250.dp else 292.dp, header = header) {
        if (picking) {
            PlaylistPicker(playlists, onBack = { picking = false }, onNew = { onDismiss(); creating = true }) { playlist ->
                run {
                    val ok = runCatching { remote.api.playlistAddTracks(playlist.id, listOf(type to id)) }.isSuccess
                    Toast.makeText(
                        context, if (ok) context.getString(R.string.playlist_added, playlist.name) else context.getString(R.string.playlist_add_failed),
                        Toast.LENGTH_SHORT,
                    ).show()
                }
            }
            return@GlassMenu
        }
        // Orden de Apple Music en iOS 27 (grabación del usuario, 2026-12-04), con lo que Cider permite (como iOS):
        // fila de arriba Biblioteca · Favorita · Compartir (con el permiso de cuenta; sin él, Reproducir ·
        // Compartir), luego Añadir a una playlist, A continuación / Al final, Ir al álbum / al artista y Sugerir menos.
        fun act(done: Int, block: suspend () -> Unit) {
            onDismiss()
            scope.launch {
                val ok = runCatching { block() }.isSuccess
                Toast.makeText(context, if (ok) done else R.string.account_failed, Toast.LENGTH_SHORT).show()
            }
        }
        val url = links?.url
        Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 8.dp)) {
            if (account) {
                if (!type.startsWith("library-")) QuickAction(MenuIcons.AddToLibrary, stringResource(R.string.account_add_library)) {
                    act(R.string.account_added_library) { remote.api.account.addToLibrary(type, id) }
                }
                val favorite = rating == cider.remote.Rating.Favorite
                QuickAction(if (favorite) MenuIcons.StarOff else MenuIcons.Star, stringResource(if (favorite) R.string.account_unfavorite else R.string.account_favorite)) {
                    act(if (favorite) R.string.account_unfavorited else R.string.account_favorited) {
                        remote.api.account.setRating(type, id, if (favorite) null else cider.remote.Rating.Favorite)
                    }
                }
            } else if (!nowPlaying) {
                QuickAction(MenuIcons.Play, stringResource(R.string.action_play)) { run { remote.api.playItem(type, id) } }
            }
            QuickAction(MenuIcons.Share, stringResource(R.string.action_share), enabled = url != null) { url?.let { onDismiss(); shareLink(context, it) } }
        }
        HorizontalDivider(color = Apple.colors.separator)
        MenuRow(MenuIcons.AddToPlaylist, stringResource(R.string.action_add_to_playlist)) {
            picking = true
            if (playlists == null) scope.launch {
                playlists = runCatching { remote.api.playlists(limit = 100).items.filter { it.canEdit } }.getOrDefault(emptyList())
            }
        }
        if (!nowPlaying) {
            HorizontalDivider(color = Apple.colors.separator)
            MenuRow(MenuIcons.PlayNext, stringResource(R.string.action_play_next)) { run { remote.api.queueAddNext(type, id) }; QueueNotice.show(QueueNotice.Kind.Next); OwnQueue.refreshSoon(scope, remote) }
            // Sin cola propia, "al final" sería lo mismo que "a continuación" (como iOS): no se enseña.
            if (OwnQueue.hasItems) MenuRow(MenuIcons.PlayLast, stringResource(R.string.action_play_last)) {
                run { remote.api.queueAddLater(type, id) }; QueueNotice.show(QueueNotice.Kind.Last); OwnQueue.refreshSoon(scope, remote)
            }
        }
        val album = links?.album
        val artist = links?.artist
        HorizontalDivider(color = Apple.colors.separator)
        // Con la tarjeta encima (mantener pulsado) los nombres ya están en ella: sin subtítulo (decisión del usuario).
        // Sin tarjeta (el …), el nombre debajo; mientras llega la consulta, en blanco (la fila ya mide lo que medirá).
        MenuRow(
            MenuIcons.Album, stringResource(R.string.action_go_to_album), if (header != null) null else album?.name ?: " ", enabled = album != null,
            color = if (album != null) Apple.colors.label else Apple.colors.label.copy(alpha = 0.35f),
        ) {
            album?.let { onDismiss(); it.toRoute()?.let(open) }
        }
        MenuRow(
            MenuIcons.Artist, stringResource(R.string.action_go_to_artist), if (header != null) null else artist?.name ?: " ", enabled = artist != null,
            color = if (artist != null) Apple.colors.label else Apple.colors.label.copy(alpha = 0.35f),
        ) {
            artist?.let { onDismiss(); it.toRoute()?.let(open) }
        }
        if (account) {
            HorizontalDivider(color = Apple.colors.separator)
            val less = rating == cider.remote.Rating.SuggestLess
            MenuRow(MenuIcons.ThumbsDown, stringResource(if (less) R.string.account_undo_suggest_less else R.string.account_suggest_less)) {
                act(if (less) R.string.account_unsuggested_less else R.string.account_suggested_less) {
                    remote.api.account.setRating(type, id, if (less) null else cider.remote.Rating.SuggestLess)
                }
            }
        }
    }
}

/** Esquinas de todos los menús de vidrio: 31 dp, como los de iOS 27 (decisión del usuario, 2026-11-28; antes 22). */
val GlassMenuCorner = 31.dp

/**
 * Menú emergente de vidrio líquido: sale de su botón cambiando de forma ([MorphMenu]), en **todos** los menús de
 * la app (pedido por el usuario el 2026-11-28; antes solo el ⋮ de cabecera, y el resto era un `DropdownMenu`).
 * Con [LocalMenuMorph] (el ⋮ de cabecera) usa ese ancla, que trae la copia del botón; si no, el ancla es el
 * elemento que lo contiene, como en `DropdownMenu`: la caja con el botón, o un punto en la esquina de la fila.
 * [offset] ya no se usa: el menú se coloca solo según dónde esté el botón.
 */
@Composable
fun GlassMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    width: Dp = 292.dp,
    @Suppress("UNUSED_PARAMETER") offset: androidx.compose.ui.unit.DpOffset = androidx.compose.ui.unit.DpOffset(0.dp, 0.dp),
    header: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    LocalMenuMorph.current?.let { MorphMenu(expanded, onDismiss, it, width, header, content); return }
    val anchor = remember { MenuMorphAnchor() }
    // Solo se sigue la posición con el menú a la vista: hay un menú por fila en las listas y medirlos todos en
    // cada fotograma de desplazamiento costaría.
    if (expanded || anchor.active) Box(
        Modifier.onGloballyPositioned { c ->
            // Con tarjeta (mantener pulsada una canción) el ancla es la fila entera: la caja del menú va dentro de
            // una esquina de la fila (o de su carátula), así que es el abuelo.
            val holder = if (header != null) c.parentLayoutCoordinates?.parentLayoutCoordinates else c.parentLayoutCoordinates
            holder?.takeIf { it.isAttached }?.let { p ->
                val at = p.positionOnScreen()
                anchor.bounds = androidx.compose.ui.geometry.Rect(at.x, at.y, at.x + p.size.width, at.y + p.size.height)
            }
        },
    )
    MorphMenu(expanded, onDismiss, anchor, width, header, content)
}

/** Acción rápida: icono y etiqueta debajo (fila de arriba del menú de iOS 27). */
@Composable
private fun androidx.compose.foundation.layout.RowScope.QuickAction(icon: ImageVector, label: String, enabled: Boolean = true, onClick: () -> Unit) {
    Column(
        Modifier.weight(1f).alpha(if (enabled) 1f else 0.35f).clip(RoundedCornerShape(12.dp))
            .combinedClickableCompat(onClick = if (enabled) onClick else null)
            .semantics { contentDescription = label; role = Role.Button }.padding(vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // iOS 27: icono suelto (sin círculo) con el texto debajo.
        Icon(icon, null, tint = Apple.colors.label, modifier = Modifier.padding(top = 4.dp).size(22.dp))
        Text(label, style = Apple.type.caption, color = Apple.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
    }
}

/**
 * Fila de menú: icono, título y subtítulo opcional. El icono va siempre del color del texto ([color]; pedido por
 * el usuario) y con los de [MenuIcons]. Desactivada, no atiende toques.
 */
@Composable
fun MenuRow(
    icon: ImageVector, title: String, subtitle: String? = null,
    color: Color = Apple.colors.label, enabled: Boolean = true, onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .then(if (enabled) Modifier.combinedClickableCompat(onClick = onClick).semantics { role = Role.Button } else Modifier)
            .padding(horizontal = 18.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = color, modifier = Modifier.size(22.dp))
        Column(Modifier.padding(start = 14.dp)) {
            Text(title, style = Apple.type.body, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
            subtitle?.let { Text(it, style = Apple.type.footnote, color = Apple.colors.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
    }
}

/** Lista de playlists editables de la biblioteca; sustituye al menú hasta elegir una. */
@Composable
private fun PlaylistPicker(playlists: List<LibraryPlaylist>?, onBack: () -> Unit, onNew: () -> Unit, onPick: (LibraryPlaylist) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(start = 6.dp, end = 16.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        CircleButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.action_back), onBack, size = 36.dp, background = Color.Transparent, border = null)
        Text(stringResource(R.string.action_add_to_playlist), style = Apple.type.headline.copy(fontWeight = FontWeight.SemiBold), color = Apple.colors.label)
    }
    HorizontalDivider(color = Apple.colors.separator)
    MenuRow(MenuIcons.Add, stringResource(R.string.playlist_new), onClick = onNew)
    when {
        playlists == null -> Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
            ActivitySpinner(spinning = true, progress = { 1f }, modifier = Modifier.size(22.dp))
        }
        playlists.isEmpty() -> Text(
            stringResource(R.string.playlists_none_editable), style = Apple.type.subhead, color = Apple.colors.secondaryLabel,
            modifier = Modifier.padding(16.dp),
        )
        else -> Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState())) {
            playlists.forEach { p ->
                Row(
                    Modifier.fillMaxWidth().combinedClickableCompat(onClick = { onPick(p) }).padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ArtworkImage(p.artwork, 36.dp, shape = RoundedCornerShape(4.dp), px = 120)
                    Text(p.name, style = Apple.type.body, color = Apple.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 12.dp))
                }
            }
        }
    }
}

/** Pide el nombre de una playlist (crear o cambiar el nombre). Cider no deja borrarlas: crear es definitivo. */
@Composable
fun PlaylistNameDialog(title: String, initial: String, confirm: String, onDismiss: () -> Unit, onConfirm: (String) -> Unit) {
    // Con el cursor al final y el teclado abierto, como el diálogo de iOS.
    var field by remember { mutableStateOf(androidx.compose.ui.text.input.TextFieldValue(initial, androidx.compose.ui.text.TextRange(initial.length))) }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    androidx.compose.runtime.LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    val name = field.text
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            androidx.compose.material3.OutlinedTextField(
                value = field, onValueChange = { field = it }, singleLine = true,
                label = { Text(stringResource(R.string.playlist_name)) },
                modifier = Modifier.focusRequester(focus),
            )
        },
        confirmButton = {
            androidx.compose.material3.TextButton(enabled = name.isNotBlank(), onClick = { onConfirm(name.trim()) }) { Text(confirm) }
        },
        dismissButton = { androidx.compose.material3.TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

fun shareLink(context: Context, url: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
    context.startActivity(Intent.createChooser(send, null))
}

/** Lo que enseña la tarjeta de encima del menú al mantener pulsada una canción. */
data class SongPreview(val title: String, val artist: String?, val album: String?, val artwork: cider.remote.model.Artwork?)

/**
 * Tarjeta de la canción al mantenerla pulsada (Apple Music en iOS 27, capturas del usuario del 2026-12-04):
 * carátula de 92 dp con esquinas de 14 a 16 dp de los bordes, 17 dp hasta el texto y 13 al borde derecho; título
 * de 17 en seminegrita, artista de 15 y álbum de 13 en gris; ancho según el texto. Sigue el tema del sistema, no
 * el de la página: blanca en claro, (25, 24, 27) en oscuro.
 */
@Composable
private fun SongPreviewCard(p: SongPreview, albumName: String?) {
    val dark = androidx.compose.foundation.isSystemInDarkTheme()
    val bg = songCardColor(dark)
    val fg = if (dark) Color.White else Color.Black
    val gray = Color(0xFF868686)
    val maxW = (androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp - 40).dp
    // Sin fondo propio cuando la pinta el menú (sale del miniplayer: ver MorphMenu y MenuMorphAnchor.card).
    val chrome = LocalCardChrome.current
    Row(
        Modifier.widthIn(max = maxW)
            .then(
                if (chrome) Modifier.shadow(18.dp, RoundedCornerShape(SongCardCorner), ambientColor = Color.Black.copy(0.3f), spotColor = Color.Black.copy(0.3f))
                    .clip(RoundedCornerShape(SongCardCorner)).background(bg)
                else Modifier,
            )
            .padding(start = 16.dp, top = 16.dp, bottom = 15.dp, end = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ArtworkImage(p.artwork, 92.dp, shape = RoundedCornerShape(14.dp), px = 300)
        Column(Modifier.padding(start = 17.dp)) {
            Text(p.title, style = Apple.type.headline, color = fg, maxLines = 2, overflow = TextOverflow.Ellipsis)
            p.artist?.let { Text(it, style = Apple.type.subhead, color = gray, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            // Siempre con su renglón: si el álbum llega después, la tarjeta no crece.
            Text(albumName ?: " ", style = Apple.type.footnote, color = gray, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Fondo de la tarjeta de canción: blanca en claro y (25, 24, 27) en oscuro, según el tema del sistema. */
internal fun songCardColor(dark: Boolean) = if (dark) Color(0xFF19181B) else Color.White

/** Esquinas de la tarjeta de canción (iOS 27). */
internal val SongCardCorner = 26.dp

/** Falso cuando el fondo, la sombra y el recorte de la tarjeta los pone quien la aloja (el menú que sale del miniplayer). */
internal val LocalCardChrome = androidx.compose.runtime.staticCompositionLocalOf { true }
