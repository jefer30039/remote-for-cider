package cider.remote.app.ui.components

import android.content.Context
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.BugReport
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.WifiFind
import androidx.compose.material.icons.filled.Memory
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.LibraryAdd
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.NewReleases
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.WavingHand
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.SwipeRight
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import cider.remote.app.R
import cider.remote.app.data.UpdateChecker
import cider.remote.app.ui.Apple
import kotlinx.coroutines.launch

/** Una novedad: icono en el acento, titular y una o dos frases. */
data class NewsItem(val icon: ImageVector, @StringRes val title: Int, @StringRes val body: Int)

/**
 * Pantalla de novedades tras actualizar, como la "What's New in Apple Music" de iOS (captura del usuario del
 * 2026-11-29). Las novedades se escriben aquí a mano en cada versión (con sus textos en inglés y español), no se
 * leen de GitHub: así llevan icono y funcionan sin red. Una versión sin entrada (solo arreglos) no enseña nada.
 *
 * Se enseña una vez por versión: [pending] junta las de todas las versiones posteriores a la última vista (si
 * alguien se salta una, ve las dos), la más nueva primero. Quien instala la app desde cero no la ve: al emparejar
 * se da por vista ([markSeen]).
 */
object WhatsNew {
    /** Novedades por versión (`versionName`), la más nueva primero. */
    private val releases: List<Pair<String, List<NewsItem>>> = listOf(
        "1.7.0" to listOf(
            NewsItem(Icons.Filled.Sync, R.string.news_170_cider41_title, R.string.news_170_cider41_body),
            NewsItem(Icons.Filled.Link, R.string.news_170_pairing_title, R.string.news_170_pairing_body),
        ),
        "1.6.10" to listOf(
            NewsItem(Icons.Filled.TouchApp, R.string.news_1610_menu_title, R.string.news_1610_menu_body),
            NewsItem(Icons.Filled.Radio, R.string.news_1610_radio_title, R.string.news_1610_radio_body),
        ),
        "1.6.9" to listOf(
            NewsItem(Icons.Filled.OpenInFull, R.string.news_169_player_title, R.string.news_169_player_body),
            NewsItem(Icons.AutoMirrored.Filled.QueueMusic, R.string.news_169_notice_title, R.string.news_169_notice_body),
            NewsItem(Icons.Filled.Search, R.string.news_169_search_title, R.string.news_169_search_body),
        ),
        "1.6.8" to listOf(
            NewsItem(Icons.Filled.TouchApp, R.string.news_168_hold_title, R.string.news_168_hold_body),
            NewsItem(Icons.Filled.SwipeRight, R.string.news_168_swipe_title, R.string.news_168_swipe_body),
            NewsItem(Icons.Filled.MoreHoriz, R.string.news_168_sheet_title, R.string.news_168_sheet_body),
        ),
        "1.6.6" to listOf(
            NewsItem(Icons.Filled.WifiFind, R.string.news_166_welcome_title, R.string.news_166_welcome_body),
            NewsItem(Icons.Filled.Radio, R.string.news_166_radio_title, R.string.news_166_radio_body),
            NewsItem(Icons.Filled.BugReport, R.string.news_166_crash_title, R.string.news_166_crash_body),
        ),
        "1.6.5" to listOf(
            NewsItem(Icons.Filled.Person, R.string.news_165_artist_title, R.string.news_165_artist_body),
            NewsItem(Icons.Filled.AutoAwesome, R.string.news_165_glass_title, R.string.news_165_glass_body),
            NewsItem(Icons.Filled.Memory, R.string.news_165_crash_title, R.string.news_165_crash_body),
        ),
        "1.6.4" to listOf(
            NewsItem(Icons.Filled.Star, R.string.news_164_favorites_title, R.string.news_164_favorites_body),
            NewsItem(Icons.Filled.LibraryAdd, R.string.news_164_library_title, R.string.news_164_library_body),
            NewsItem(Icons.Filled.Refresh, R.string.news_164_refresh_title, R.string.news_164_refresh_body),
        ),
        "1.6.3" to listOf(
            NewsItem(Icons.Filled.MusicNote, R.string.news_163_launch_title, R.string.news_163_launch_body),
            NewsItem(Icons.Filled.NewReleases, R.string.news_163_news_title, R.string.news_163_news_body),
            NewsItem(Icons.Filled.WavingHand, R.string.news_163_welcome_title, R.string.news_163_welcome_body),
        ),
        "1.6.2" to listOf(
            NewsItem(Icons.Filled.MusicNote, R.string.news_162_icon_title, R.string.news_162_icon_body),
            NewsItem(Icons.Filled.AutoAwesome, R.string.news_162_glass_title, R.string.news_162_glass_body),
            NewsItem(Icons.Filled.NotificationsActive, R.string.news_162_notification_title, R.string.news_162_notification_body),
        ),
    )

    private const val Prefs = "novedades"
    private const val Seen = "vista"
    /** Más que esto no cabe sin desplazar en un teléfono. */
    private const val MaxItems = 5

    /** Lo que hay que enseñar ahora; vacío si no hay nada nuevo desde la última versión vista. */
    fun pending(context: Context, installed: String): List<NewsItem> {
        val seen = context.getSharedPreferences(Prefs, Context.MODE_PRIVATE).getString(Seen, null)
        return releases
            .filter { (version, _) ->
                UpdateChecker.compareVersions(version, installed) <= 0 &&
                    // Sin versión vista (se actualiza desde una anterior a esta pantalla): solo la instalada.
                    (if (seen == null) version == installed else UpdateChecker.compareVersions(version, seen) > 0)
            }
            .flatMap { it.second }
            .take(MaxItems)
    }

    /** Las de la versión más reciente con entrada que no pase de la instalada (para abrirlas desde Acerca de). */
    fun latest(installed: String): List<NewsItem> =
        releases.firstOrNull { UpdateChecker.compareVersions(it.first, installed) <= 0 }?.second.orEmpty()

    fun markSeen(context: Context, installed: String) {
        context.getSharedPreferences(Prefs, Context.MODE_PRIVATE).edit().putString(Seen, installed).apply()
    }
}

/**
 * Hoja de novedades: "Novedades de Remote for Cider" a la izquierda, la lista con iconos y "Continuar" en
 * cápsula abajo. Medidas sacadas de la captura de iOS (pantalla de 393 pt): márgenes de 34, título de 22 en
 * negrita a ~80 del borde de la hoja, iconos de ~35 centrados a 55 del borde y texto a 86, cuerpo de 17 en gris.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WhatsNewSheet(items: List<NewsItem>, version: String, onDismiss: () -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val uriHandler = LocalUriHandler.current
    fun close() { scope.launch { state.hide() }.invokeOnCompletion { onDismiss() } }
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = state,
        modifier = Modifier.windowInsetsPadding(WindowInsets.statusBars).padding(top = 10.dp),
        containerColor = if (Apple.colors.isDark) SheetDark else Color.White,
        shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
        dragHandle = null,
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            Column(Modifier.widthIn(max = 560.dp).fillMaxSize().navigationBarsPadding().padding(horizontal = 34.dp)) {
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                    Spacer(Modifier.height(80.dp))
                    Text(stringResource(R.string.news_title), style = Apple.type.title2, color = Apple.colors.label)
                    Spacer(Modifier.height(34.dp))
                    Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
                        items.forEach { item ->
                            Row(horizontalArrangement = Arrangement.spacedBy(17.dp)) {
                                Box(Modifier.size(35.dp), contentAlignment = Alignment.Center) {
                                    Icon(item.icon, null, tint = Apple.colors.accent, modifier = Modifier.size(32.dp))
                                }
                                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(stringResource(item.title), style = Apple.type.headline, color = Apple.colors.label)
                                    Text(stringResource(item.body), style = Apple.type.body, color = Apple.colors.secondaryLabel)
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(24.dp))
                }
                Text(
                    stringResource(R.string.news_full_notes), style = Apple.type.footnote, color = Apple.colors.accentText,
                    modifier = Modifier.clip(RoundedCornerShape(6.dp))
                        .combinedClickableCompat(onClick = { uriHandler.openUri("${UpdateChecker.REPO_URL}/releases/tag/v$version") })
                        .padding(vertical = 6.dp),
                )
                Spacer(Modifier.height(14.dp))
                Box(
                    Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape).background(Apple.colors.accent)
                        .combinedClickableCompat(onClick = ::close).semantics { role = Role.Button },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(stringResource(R.string.news_continue), style = Apple.type.headline, color = Color.White)
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }
}

