package cider.remote.app.ui.library

import android.content.Context
import android.widget.Toast
import androidx.compose.runtime.mutableStateMapOf
import cider.remote.CiderRemote
import cider.remote.app.R
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/**
 * Artistas favoritos (permiso `account`), como en iOS (commit 0595f16 de `ios`, `Account.swift`): los artistas no tienen
 * valoración, van por Favoritos de Apple Music (`AppleMusicAccount.artistFavorite/setArtistFavorite`). Estado en memoria
 * por id de **catálogo**; sin entrada = no se sabe (el botón sale desactivado, no se da por "no favorito"). Se vacía con
 * cada conexión nueva (otro token, otra cuenta).
 */
object ArtistFavorites {
    val state = mutableStateMapOf<String, Boolean>()
    private val scope = MainScope()

    fun clear() = state.clear()

    suspend fun load(remote: CiderRemote, catalogId: String) {
        runCatching { remote.api.account.artistFavorite(catalogId) }.onSuccess { state[catalogId] = it }
    }

    /** Optimista: cambia al instante y avisa; si Apple falla, vuelve al estado anterior y lo dice. */
    fun toggle(context: Context, remote: CiderRemote, catalogId: String) {
        val current = state[catalogId] ?: return
        state[catalogId] = !current
        Toast.makeText(context, if (current) R.string.account_unfavorited else R.string.account_favorited, Toast.LENGTH_SHORT).show()
        scope.launch {
            runCatching { remote.api.account.setArtistFavorite(catalogId, !current) }.onFailure {
                state[catalogId] = current
                Toast.makeText(context, R.string.account_failed, Toast.LENGTH_SHORT).show()
            }
        }
    }
}

/** Lo que la página de artista abierta ofrece a la barra de arriba (Compartir y "…" viven en MainScreen). */
data class ArtistPageActions(val catalogId: String, val shuffle: () -> Unit)

/** Páginas de artista con ficha de catálogo, por id de su ruta. */
object ArtistPages {
    val byRoute = mutableStateMapOf<String, ArtistPageActions>()
}
