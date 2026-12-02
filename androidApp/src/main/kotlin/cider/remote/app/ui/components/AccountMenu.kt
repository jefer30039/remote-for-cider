package cider.remote.app.ui.components

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import cider.remote.AccountAccess
import cider.remote.CiderRemote
import cider.remote.PairingResult
import cider.remote.Rating
import cider.remote.app.R
import cider.remote.app.app
import cider.remote.app.ui.Apple
import cider.remote.app.ui.pairing.PairingScopes
import kotlinx.coroutines.launch

/**
 * Si la conexión tiene el permiso `account` de Cider (favoritos y biblioteca en la cuenta de Apple Music, ver
 * `AppleMusicAccount`). Se consulta al conectar ([refresh]); null mientras no se sabe.
 */
object AccountGate {
    var access by mutableStateOf<AccountAccess?>(null)
        private set

    suspend fun refresh(remote: CiderRemote) {
        access = runCatching { remote.api.account.access() }.getOrNull()
    }

    /** Pide a Cider el permiso nuevo (diálogo en el PC); al aprobarse la sesión cambia de token y se reconecta. */
    fun request(context: Context) {
        Toast.makeText(context, R.string.account_enable_hint, Toast.LENGTH_LONG).show()
        context.app.session.requestScopes(PairingScopes) { result ->
            val text = if (result is PairingResult.Approved) R.string.account_enabled else R.string.account_enable_failed
            Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
        }
    }
}

/**
 * Filas de cuenta en los menús de canción, álbum y playlist (como en Apple Music): añadir a la biblioteca (solo lo
 * que es del catálogo), favorito y "sugerir menos". La valoración actual se lee al abrir el menú.
 */
@Composable
fun ColumnScope.AccountRows(remote: CiderRemote, expanded: Boolean, type: String, id: String, onDismiss: () -> Unit) {
    if (AccountGate.access != AccountAccess.Granted) return
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val rating by produceState<Rating?>(null, expanded, id) {
        if (expanded) value = runCatching { remote.api.account.rating(type, id) }.getOrNull()
    }
    fun act(done: Int, block: suspend () -> Unit) {
        onDismiss()
        scope.launch {
            val ok = runCatching { block() }.isSuccess
            Toast.makeText(context, if (ok) done else R.string.account_failed, Toast.LENGTH_SHORT).show()
        }
    }
    HorizontalDivider(color = Apple.colors.separator)
    if (!type.startsWith("library-")) {
        MenuRow(MenuIcons.AddToLibrary, stringResource(R.string.account_add_library)) {
            act(R.string.account_added_library) { remote.api.account.addToLibrary(type, id) }
        }
    }
    val favorite = rating == Rating.Favorite
    MenuRow(if (favorite) MenuIcons.StarOff else MenuIcons.Star, stringResource(if (favorite) R.string.account_unfavorite else R.string.account_favorite)) {
        act(if (favorite) R.string.account_unfavorited else R.string.account_favorited) {
            remote.api.account.setRating(type, id, if (favorite) null else Rating.Favorite)
        }
    }
    val less = rating == Rating.SuggestLess
    MenuRow(MenuIcons.ThumbsDown, stringResource(if (less) R.string.account_undo_suggest_less else R.string.account_suggest_less)) {
        act(if (less) R.string.account_unsuggested_less else R.string.account_suggested_less) {
            remote.api.account.setRating(type, id, if (less) null else Rating.SuggestLess)
        }
    }
}

/**
 * Confirmación de vidrio con la acción en rojo, con el diseño del aviso de modo ([AppearanceDialog], el diálogo de la
 * demo de Kyant): tarjeta de esquinas de 48 dp sobre la página oscurecida, título, texto y dos cápsulas. El vidrio lee
 * la página por [LocalGlassBackdrop] como los menús, que también viven en otra ventana; en modo rendimiento, tarjeta
 * lisa y opaca (pedido del usuario, 2026-11-30).
 */
@Composable
fun ConfirmDialog(
    title: String, text: String, confirm: String, onDismiss: () -> Unit,
    confirmColor: androidx.compose.ui.graphics.Color = androidx.compose.ui.graphics.Color(0xFFFF3B30),
    cancel: String? = null,
    extra: Pair<String, () -> Unit>? = null,
    onConfirm: () -> Unit,
) {
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onDismiss,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        // El oscurecido lo pone la tarjeta (como el aviso de modo), no la ventana del diálogo.
        val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
        androidx.compose.runtime.SideEffect { window?.setDimAmount(0f) }
        val lite = cider.remote.app.ui.Appearance.lite
        val glass = LocalGlassBackdrop.current
        val backdrop = glass?.takeUnless { lite }?.let { rememberSharedBackdrop(it) }
        val dark = Apple.colors.isDark
        val content = if (dark) androidx.compose.ui.graphics.Color.White else androidx.compose.ui.graphics.Color.Black
        val container = if (dark) androidx.compose.ui.graphics.Color(0xFF121212).copy(0.4f) else androidx.compose.ui.graphics.Color(0xFFFAFAFA).copy(0.6f)
        val dim = if (dark) androidx.compose.ui.graphics.Color(0xFF121212).copy(0.56f) else androidx.compose.ui.graphics.Color(0xFF29293A).copy(0.23f)
        GlassDialogCard(
            backdrop = backdrop, dark = dark, container = container, dim = dim, onDismiss = onDismiss,
            title = title, text = text, content = content,
            secondary = (cancel ?: stringResource(R.string.action_cancel)) to onDismiss,
            primary = Triple(confirm, confirmColor, onConfirm),
            extra = extra,
        )
    }
}
