import Shared
import SwiftUI
import UIKit

/// Carátulas ya bajadas y decodificadas, en memoria. `AsyncImage` nunca entrega la imagen en el primer
/// fotograma aunque esté en la caché de red: al volver a una lista o abrir un álbum cada celda pasaba por
/// el cuadro de color con la nota, y al abrir la hoja de reproducción su carátula también.
@MainActor
enum ImageCache {
    private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    static func peek(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    /// Baja la imagen y la decodifica fuera del hilo principal (así no se decodifica al pintarla, en
    /// plena animación).
    static func load(_ url: URL) async -> UIImage? {
        if let hit = peek(url) { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: url as NSURL, cost: Int(pixels) * 4)
        return image
    }

    /// Deja listas las carátulas que van a hacer falta enseguida (la canción que empieza a sonar).
    static func prefetch(_ artwork: Shared.Artwork?, pixels: [Int32]) {
        for px in pixels {
            guard let url = artwork?.sized(px: px).flatMap({ URL(string: $0) }), peek(url) == nil else { continue }
            Task { _ = await load(url) }
        }
    }
}

/// Carátula de Apple Music: pide a mzstatic el tamaño justo y, mientras carga, enseña su color de fondo.
/// Si ya está en memoria sale en el primer fotograma, sin pasar por el marcador.
struct CoverImage: View {
    let artwork: Shared.Artwork?
    var pixels: Int32 = 600
    var corner: CGFloat = 8
    /// Sin carga: el color de fondo con una nota (falso: transparente, para poner una carátula pequeña debajo).
    var placeholder = true
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        let url = artwork?.sized(px: pixels).flatMap { URL(string: $0) }
        let image = url.flatMap { loaded?.url == $0 ? loaded?.image : ImageCache.peek($0) }
        Group {
            if let image {
                // Llena el marco que le den y se recorta a él, como la imagen de espera: con una carátula
                // que no es cuadrada (hay playlists con portada apaisada) `scaledToFill` a secas mide más
                // que el marco y se salía de la tarjeta (lo vio el usuario en Inicio, 2026-12-04).
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
            } else if !placeholder {
                Color.clear
            } else {
                Rectangle()
                    .fill(Color(hex: artwork?.bgColor) ?? Color(.secondarySystemFill))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.title)
                            .foregroundStyle(.tertiary)
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: url) {
            guard let url, loaded?.url != url, ImageCache.peek(url) == nil else { return }
            if let image = await ImageCache.load(url), !Task.isCancelled { loaded = (url, image) }
        }
    }
}

extension Color {
    /// `"081418"` → color; los `bgColor` de Apple vienen sin `#`.
    init?(hex: String?) {
        guard let hex, let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else {
            return nil
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// `125` → `"2:05"`.
func formatTime(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", s / 60, s % 60)
}
