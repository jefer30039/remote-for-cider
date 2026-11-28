# Menú que sale de un botón de vidrio en iOS 26/27: cómo se abre y se cierra

Investigación del 2026-11-28 para copiar en Android (Remote for Cider) la animación con la que el "…" de la barra de iOS se convierte en su menú y vuelve a ser botón. Sigue a [botones-vidrio-ios.md](botones-vidrio-ios.md) (aparición de los botones de barra) y no repite lo que está allí.

Material:
- Grabación del simulador de iOS 27 (iPhone 18 Pro Max, 1320 × 2868 px = 440 × 956 pt, escala 3): `~/cider-remote-ios-capturas/2026-11-27-run45976616154/32-vidrio-menu-de-barra.mp4`. Es el recorrido `testGlassLabMenu` de `iosApp/UITests/DemoFlows.swift` sobre `GlassLab.swift` (rama `ios`): un `Menu` de SwiftUI con cuatro filas y un separador en un `ToolbarItem(placement: .topBarTrailing)` con icono "ellipsis". Hay tres aperturas en la raíz (el "…" va solo) y dos en una página empujada (el "…" va en una cápsula con Compartir). Se cierra tocando fuera, en (0,3; 0,88) de la ventana. El fondo son franjas de colores de 70 pt.
- El código y la documentación de la librería Flutter `liquid_glass_widgets` (MIT), que dice estar calibrada con trazas de `CALayer.presentation()` a 60 fps de iOS 27. Se ha leído en el repositorio `sdegenaar/liquid_glass_widgets`, rama main: `docs/LIQUID_MORPH_ENGINE.md`, `lib/utils/liquid_morph_physics.dart`, `docs/POPOVER_BLUR_RAMP.md` y `CHANGELOG.md`.
- La documentación de Apple y la WWDC.

Etiquetas, como en el informe anterior:
- **[Apple]**: documentación, HIG o transcripción de la WWDC.
- **[Medido]**: lo he medido yo en la grabación; se indica el fotograma con su tiempo real en segundos.
- **[Tercero]**: lo dice o lo usa la librería Flutter u otra fuente externa. Si ellos dicen haberlo trazado en iOS, pone "[Tercero, trazado]".
- **[Deducido]**: conclusión mía a partir de lo anterior.

**Cómo se midió.** Se usaron los 621 fotogramas reales. simctl solo guarda un fotograma cuando la pantalla cambia, así que los tiempos son irregulares. Se listaron con `ffmpeg -vf showinfo` y se extrajeron con `-fps_mode passthrough -enc_time_base demux`. Para cada fotograma se calculó la diferencia con un fotograma de reposo, una máscara con umbral, la componente principal y la caja de la forma. El radio de las esquinas se ajustó a un círculo sobre el perfil del borde superior. La nitidez del contenido es la varianza del laplaciano en el 60 % central de la forma, y su contraste, la desviación típica. Los guiones están en `/tmp/menus/` (volátil): `ana2.py`, `ana3.py`, `corner2.py` y `fit.py`. Las medidas en píxeles son de pantalla (3 px = 1 pt).

**Aviso sobre los tiempos.** El simulador de CI dibuja por software y captura pocos fotogramas: de 2 a 7 por apertura. No se sabe cuándo empezó cada animación, porque la grabación no marca los toques. Por eso cada apertura se ha alineado ajustando su escala a la curva de la librería Flutter (sección 3). Los milisegundos "desde el inicio" son estimados y pueden fallar en ±20–30 ms. Las posiciones y los tamaños sí son exactos.

---

## 1. Resumen

**Abrir (~0,3–0,4 s):**
1. Al tocar, el botón de vidrio se ilumina:
   - se blanquea, el icono pasa a gris y crece un 3 %;
   - en la cápsula del grupo, el brillo empieza en la parte tocada y se extiende a toda la cápsula.
2. Al arrancar el menú, el vidrio del botón desaparece. Aparece justo debajo y a la izquierda una **gota** de vidrio pequeña, algo más alta que ancha, con el contenido muy borroso.
3. La gota **crece por escalado uniforme del panel final alrededor del centro del botón**. El punto fijo del escalado es el centro del "…", que dentro del panel cae en (0,91; 0,09) de su ancho y alto. Mientras crece es una **burbuja casi redonda**: radio de esquina = mitad del lado.
4. Al mismo tiempo **cae hacia abajo y vuelve**: un empuje vertical que llega a ~25–80 pt hacia los 100–150 ms y regresa a 0 hacia los 250 ms.
5. Al llegar a su tamaño, la burbuja **se cuadra** en el rectángulo redondeado del menú (esquinas ~31 pt) con un pequeño rebasamiento: el panel llega a ser un 1,3–2,9 % más grande y luego se asienta.
6. El contenido va dentro del vidrio y se escala con él:
   - llega borroso y tenue;
   - en el borde de la burbuja se ve muy refractado (texto curvado y reflejado);
   - se enfoca de golpe al final, hacia los 180–260 ms.
7. El fondo no se oscurece ni se desenfoca.
8. El panel final tapa el botón: su esquina superior derecha coincide con la del botón.

**Cerrar (~0,15–0,3 s, más rápido y distinto):**
1. El panel encoge alrededor del mismo punto (el centro del botón).
2. Mientras encoge se redondea hasta casi un círculo y se aparta del botón hacia abajo ~40–50 pt.
3. El contenido se emborrona y se desvanece enseguida.
4. Al final el panel es una **gota que cuelga del botón**, como una lágrima con cuello, y se reabsorbe en él.
5. El botón reaparece ~2 pt más arriba y baja a su sitio en ~0,1–0,2 s.
6. En la página empujada, la cápsula ⋯ + Compartir vuelve un 9 % más estrecha y 5 pt más alta. Después se ensancha un 2 % por encima de su tamaño y se asienta en ~0,33 s.

Apple lo describe así: *"When showing a menu, the bubble simply pops open to reveal the content contained within"* [Apple, WWDC25 219]. Y también: *"buttons fluidly morph into menus and popovers"* [Apple, Adopting Liquid Glass].

---

## 2. La escena medida (geometría en reposo)

| Pieza | Medida | Fuente |
|---|---|---|
| Botón "…" solo (raíz) | Círculo de 136 px ≈ **45 pt**. Centro en (1194, 252) px = (398, 84) pt. Borde derecho a 1261 px (59 px = 20 pt del borde de la pantalla); borde superior a 185 px | [Medido] 29.970 s y 34.9 s |
| Cápsula ⋯ + Compartir (empujada) | 306 × 135 px = 102 × 45 pt, de x 956 a 1261 px | [Medido] 62.030 s |
| Panel del menú (4 filas + separador) | x 508–1261, y 186–936 px → **251 × 250 pt** (casi cuadrado) | [Medido] 31.257 s, 48.975 s |
| Esquinas del panel | Radio ≈ 92–100 px ≈ **31–33 pt**. Ajuste a círculo sobre el borde superior: error < 3 px². Relación ρ₀ = r / (lado/2) ≈ 0,25 | [Medido] 31.257 s (100 px), 48.830 s (92 px). La librería Flutter da ρ₀ ≈ 0,29 [Tercero] |
| Dónde queda el panel | Su esquina superior derecha **coincide con la del botón** (arriba 186 frente a 185; derecha 1261 frente a 1261). El panel tapa el botón | [Medido] |
| Punto fijo del crecimiento | El **centro del "…"**, también dentro de la cápsula (no el centro de la cápsula). En fracciones del panel: fx = 0,911, fy = 0,088 | [Medido] Ajuste de todas las cajas (sección 6), error ≤ 5–15 px. La librería Flutter da `anchorPoint` (0,244; 0,088) en su menú trazado [Tercero, trazado] |
| Sombra del panel | Oscurece el fondo un 8 % junto al borde inferior, un 5 % a 30 px, un 3 % a 60 px y nada a ~100 px (33 pt). Por los lados: 6 % a 4 px, 2 % a 45 px. Cae hacia abajo | [Medido] 31.257 s, cociente de luminancia con el reposo |
| Desenfoque del fondo dentro del panel | El borde entre dos franjas se reparte en ~200 px: σ del orden de 60–70 px (≈ 20 pt), más un velo claro. Es mucho más esmerilado que el botón | [Medido] perfil en x = 1235 px, 31.257 s (aproximado) |
| Oscurecido o desenfoque del resto de la pantalla | **Ninguno.** Diferencia máxima de 5–8/255 lejos del menú, sin sesgo | [Medido] 31.257 s y 64.07 s frente al reposo |

---

## 3. Abrir, por fases

Tiempos en ms desde el inicio estimado de la animación de cada apertura (A1 a A5 = 1.ª a 5.ª apertura). Escala `s` = ancho del panel / ancho final. Deriva = cuánto está el panel más abajo de lo que daría el escalado puro.

### Fase 0: pulsación del botón (antes del menú)

| Qué | Valor | Fuente |
|---|---|---|
| Vidrio | Se blanquea: interior de (229,175,106) a (238,210,158) sobre naranja. Transición de ~50 ms | [Medido] 29.008→29.058 s, 48.247→48.293 s |
| Icono | De negro a gris (≈ 90/255 sobre ese fondo: atenuado) | [Medido] mismos fotogramas |
| Tamaño | ×1,03 (136 → 139–140 px), centrado | [Medido] 39.142 s, 48.293 s |
| Grupo (cápsula) | Crece de 306 × 135 a 317 × 140 px (×1,035). El brillo empieza en la mitad tocada (la del "…") y se extiende a toda la cápsula | [Medido] 71.197 s, 62.638 → 62.803 s |
| Justo antes del menú | Halo más oscuro y amplio por debajo: la caja de la diferencia crece 22 px hacia abajo | [Medido] 30.365, 39.482, 48.535 y 71.452 s |
| De la pulsación al menú | 0,3–1,1 s en la grabación. XCUITest en CI es lento y no se sabe si el menú se abre al bajar o al levantar el dedo. En UIKit, un botón con `showsMenuAsPrimaryAction` *"shows the menu in response to the touchDown event"* | [Medido]; [Apple] `UIControl.showsMenuAsPrimaryAction` |
| Apple | *"Liquid Glass responds to interaction by instantly flexing and energizing with light"* | [Apple] WWDC25 219 |

### Fase 1: gota (≈ 0–40 ms)

| Qué | Valor | Fuente |
|---|---|---|
| Botón | Ya no se ve en el primer fotograma del menú: ni el círculo ni, en la página empujada, la cápsula entera con Compartir. En A1 queda un **punto de vidrio de 35 px (12 pt)** a 115 px abajo a la izquierda del centro del botón (dirección 45°), junto a la burbuja | [Medido] 30.473 s (punto); 48.685, 62.943 y 71.553 s (nada) |
| Gota | 179–184 × 195–211 px (≈ 60 × 67 pt; s ≈ 0,24) a ~7–9 ms; 316 × 335 px (s ≈ 0,42) a ~34 ms. **Más alta que ancha** (1,06–1,15), con forma de huevo inclinado cuya punta mira al botón | [Medido] 62.943 s, 71.553 s, 48.685 s |
| Posición | Exactamente donde la pone el escalado del panel alrededor del centro del botón: a s = 0,24, izquierda 1032 px (modelo 1027) y derecha 1215 px (modelo 1210). Por eso aparece abajo a la izquierda del botón y no centrada en él | [Medido] |
| Contenido | Casi invisible y muy borroso (nitidez 0,4–3 % de la final, contraste 10–25 %) | [Medido] |
| La librería Flutter | El "blob" del botón se encoge a 0 en el primer 40 % y lo une a la gota un puente de metabolas (fusión SDF de hasta 28 unidades). Un botón ancho (la cápsula) se contrae en su sitio a un círculo con un muelle ω₀ = 25, ζ = 0,94 | [Tercero, trazado] |

### Fase 2: burbuja que cae (≈ 40–160 ms)

| Qué | Valor | Fuente |
|---|---|---|
| Forma | **Círculo casi perfecto**: radio = mitad del lado (ajuste 378 px en una caja de 764 px; 302 px en una de 637 px). Relación alto/ancho = 1,00 | [Medido] 30.473 s, 71.683 s |
| Tamaño | s = 0,85 a ~137 ms; 0,95–0,98 a ~160 ms | [Medido] 71.683 s; 39.822 y 63.093 s |
| Posición horizontal | La del escalado alrededor del centro del botón (error ≤ 3 px) | [Medido] |
| **Deriva vertical** | El panel está **más abajo** de lo que daría el escalado: 67 pt a ~137 ms (A5), 32 pt a ~159 ms (A4), 26 pt a ~167 ms (A2). En A1, 81 pt y 77 pt (ver anomalías). Visto así, la burbuja "cae" del botón y luego sube a su sitio | [Medido] 71.683, 63.093, 39.822, 30.473 y 30.678 s |
| La librería Flutter | El vidrio visible lo arrastra un contenedor (`MM1 TransformView`) cuyo `ty` sube hasta +46,9 pt y vuelve con −2 pt: `A·[S(τ; 24, 0,6) − S(τ; 20, 0,9)]`, pico a ~110 ms, A = 66 pt para menús de ~250 pt, 12 pt para menús de 2 filas | [Tercero, trazado] |
| Contenido | Muy borroso (nitidez 0,2–1,5 %), contraste 45–60 % del final. En A1, el borde de la burbuja **refracta el contenido** con fuerza: el texto "continuación" sale curvado y reflejado arriba, y los iconos de la izquierda, estirados | [Medido] 71.683, 63.093, 30.473 y 30.528 s |
| Vidrio | Lente muy marcada en el borde (anillo de refracción ancho) y un óvalo claro reflejado abajo, dentro de la burbuja. La sombra ya está a plena fuerza | [Medido] a simple vista en 30.473–30.678 s; sombra igual que la final (−7 % junto al borde) |
| Apple | *"When glass flexes and morphs to larger sizes – like when presenting a menu from a toolbar button – its material characteristics change to simulate a thicker, more substantial material. It casts deeper, richer shadows, has more pronounced lensing and refraction effects, and a softer scattering of light."* | [Apple] WWDC25 219 |

### Fase 3: sube y se cuadra (≈ 160–260 ms)

| Qué | Valor | Fuente |
|---|---|---|
| Tamaño | **Rebasa**: s = 1,013–1,029 (hasta 775 × 770 px frente a 753 × 750) | [Medido] 48.815, 71.782, 71.802 y 63.138 s |
| Esquinas | Se relajan de círculo a ~31 pt. Radios ajustados: 89 pt (ρ 0,74) a ~167 ms, 66 pt (ρ 0,52) a ~164 ms, 82 pt (ρ 0,64) a ~236 ms, 44 pt (ρ 0,34) a ~256 ms y 31 pt (ρ 0,25) a ~179 ms en A3. El orden por aperturas es irregular (±40 ms) por la incertidumbre del inicio | [Medido] 39.822, 48.815, 71.782, 71.802 y 48.830 s |
| La librería Flutter | ρ ≈ 0,99 hasta 140 ms; luego 0,86 a 150, 0,62 a 200, 0,37 a 250 y ρ₀ a 285 ms: `ρ = ρ₀ + (1−ρ₀)·(1 − (t−0,14)/0,145)^1,3` (t con 20 ms de retraso). En menús altos (521 pt) el círculo se suelta antes | [Tercero, trazado] |
| Deriva | Vuelve: 13–16 pt a ~160–236 ms, 2 pt a ~256 ms. Al final, el borde de arriba sube **2–3 pt por encima** de su sitio (top 177–179 px frente a 184–186) | [Medido] 48.815, 71.782, 71.802, 71.825 y 71.858 s |
| Contenido | Pasa de borroso a nítido en un tramo corto: nitidez 4–8 % a ~164–236 ms, 63 % a ~256 ms y 100 % a ~180–310 ms. Se ve **ampliado un 8 %** respecto al final (filas más separadas: 607 px frente a 560) y con el borde aún refractado (texto de abajo estirado) | [Medido] 48.815 s (8 %, ×1,08), 71.782 s (4 %), 71.802 s (63 %), 48.830 s (113 %), 71.858 s |
| La librería Flutter | Opacidad del contenido: smoothstep entre 120 y 220 ms (píxeles nítidos 0,04 a 183 ms, 0,48 a 200 ms y 0,81 a 217 ms). Desenfoque σ = 8 pt → 0 entre 130 y 230 ms | [Tercero, trazado] |

### Fase 4: asentarse (≈ 260–420 ms)

| Qué | Valor | Fuente |
|---|---|---|
| Tamaño | De 1,015–1,02 a 1,00 en 300–360 ms desde el inicio | [Medido] 71.858 s (1,015) → 71.908 s (1,007) → 72.013 s (1,00); 48.878 s → 48.975 s |
| Total | Del primer fotograma de la gota al reposo: ~0,3–0,36 s (A3–A5). La librería Flutter da ~420 ms | [Medido]; [Tercero] |
| Botón | Sigue sin verse (lo tapa el panel). No hay un "botón debajo" visible | [Medido] |

---

## 4. Cerrar

| Qué | Valor | Fuente |
|---|---|---|
| Geometría | El panel **encoge alrededor del mismo punto** (el centro del botón): a s = 0,75–0,85 los bordes izquierdo y derecho quedan a ≤ 9 px del modelo | [Medido] 34.472 s (s 0,75), 75.308 s (0,78), 66.488 s (0,85) |
| Deriva | **Se aparta hacia abajo**: 39 pt a s = 0,75, 50 pt a s = 0,78 y 49 pt a s = 0,85. Al cerrar, el borde de arriba no sigue al botón: cae | [Medido] mismos fotogramas. La librería Flutter traza 31,8 pt a 67 ms, 48,6 a 100, 36,6 a 150, 17,7 a 200 y 6,7 a 250 ms: `A·S(τ;20,1)·(1−S(τ;24,1))`, A = 49 pt (250 pt de menú) [Tercero, trazado] |
| Forma | Se redondea deprisa: 65 pt de radio a s = 0,75 (ρ 0,69), 53 pt a s = 0,78. Con s ≈ 0,54 es un óvalo blando un poco más alto que ancho (410 × 425 px) | [Medido] 34.472, 75.308 y 43.217 s. Flutter: `ρ(s) = 1 − (1−ρ₀)·s^2,2` [Tercero, trazado] |
| Gota final | Una lágrima que **cuelga del botón**: 199 × 271 px (A3) con la parte de arriba en el sitio del botón, donde se intuyen los puntos del "…", y el bulbo abajo. En la página empujada, una pera de 243 × 295 px que cuelga del centro de la cápsula, con el icono de Compartir borroso arriba | [Medido] 52.297 s y 66.573 s |
| Contenido | Se apaga y emborrona enseguida: con s = 0,75–0,85 ya tiene un 1–2 % de nitidez y un 25–40 % de contraste | [Medido]. Flutter: opacidad = u, lineal con la escala (`(s−0,2)/0,8`); σ = min(8, 28·(1−u)) [Tercero, trazado] |
| Escala del vidrio | Flutter: `0,2 + 0,8·u` con u = 1 − S(t; 18, 0,86). El vidrio sigue denso hasta u = 0,25 (~165 ms) y se disuelve en el cuello de metabolas entre ~165 y 283 ms | [Tercero, trazado] |
| Duración visible | Del primer fotograma ya encogido (s ≈ 0,75–0,85, ≈ 35–55 ms según el modelo) al botón de nuevo en su sitio: 107–118 ms. Del fotograma de la gota al botón: 22–48 ms. Unos **150–170 ms en total**, bastante menos que la apertura. La librería Flutter da ~280 ms hasta que desaparece el panel | [Medido] 34.472→34.590, 66.488→66.595 y 75.308→75.423 s; 43.217→43.265 y 52.297→52.325 s |
| ¿Es la inversa? | **No.** Es más rápido, sin la fase de burbuja redonda al principio (se redondea mientras encoge), con la deriva hacia abajo antes, y acaba en lágrima, no en gota suelta | [Medido] |

### Botón tras cerrar (rebote)

| Qué | Valor | Fuente |
|---|---|---|
| Botón solo | Reaparece con todo su tamaño (137 px), **7 px (2,3 pt) por encima** de su sitio, y baja a su posición en ~100 ms. El ancho vuelve de 138 a 136 px en ~190 ms | [Medido] 52.325 s (arriba 178) → 52.425 s (184) → 52.515 s (136 px); 43.265 s (179) → 43.388 s (184) |
| Cápsula del grupo | Vuelve **279 px de ancho (−9 %) y 162 de alto**, con un **bulto colgando** bajo el "…" (el cuello que aún se reabsorbe). Luego sube 15 px por encima de su sitio (arriba 168–170 frente a 185), se ensancha hasta 312 px (+2 %) y se asienta en ~330 ms | [Medido] 66.595 s → 66.630 s (295 px) → 66.715 s (310) → 66.752 s (312) → 66.927 s (306, reposo). A5: 75.423 s (310 px, 6 px arriba) → 75.590 s (306) |
| Brillo | Una franja clara arriba de la cápsula que se apaga en ~0,2–0,5 s | [Medido] 66.595–67.2 s (el área del grupo baja de 38 700 a 37 500 px) |
| La librería Flutter | Rebote del botón `S(17, 0,70) − S(18, 1,0)` desde t = 0 del cierre, pico a ~183 ms, 5–16 px de empuje con compresión 0,965, asentado a 530–550 ms. Un botón ancho se vuelve a ensanchar desde el centro con ω₀ = 13, ζ = 0,795, cruza su ancho a ~320 ms y salpica +1,6 % a ~400 ms | [Tercero, trazado] |
| Estado | El botón vuelve sin el brillo de la pulsación (naranja, puntos negros) | [Medido] 34.590 s en adelante |

---

## 5. Tabla de fotogramas

"t" = ms desde el inicio estimado (ajuste de escala de la sección 6). "Caja" en px de pantalla. "Deriva" = arriba medido − arriba del modelo de escalado, en pt. "Nit." = nitidez del contenido respecto al reposo de esa apertura.

### Aperturas

| Fotograma (s) | t (ms) | Caja (x; y) | s | Forma / radio | Deriva | Nit. | Qué se ve |
|---|---|---|---|---|---|---|---|
| A1 30.365 | — | botón 141 × 158 | — | — | — | — | Botón pulsado, halo |
| A1 30.473 | ? | 498–1261; 428–1187 | 1,013 | círculo (r 378 px) | **+81** | 31 % | Burbuja baja, contenido nítido pero muy refractado; punto de 35 px junto al botón |
| A1 30.528 | ? | 506–1261; 184–936 | 1,00 | círculo | 0 | 41 % | Burbuja **en la caja final** (¿anomalía?) |
| A1 30.678 | ? | 513–1257; 419–1160 | 0,99 | círculo | **+77** | 0,2 % | Burbuja baja, contenido muy borroso |
| A1 30.822 | ? | 508–1261; 213–965 | 1,00 | rect. redondeado | +9 | 6 % | Casi asentado, contenido algo bajo |
| A1 30.925 | ? | 500–1261; 179–946 | 1,01 | ~31 pt | −2 | ~100 % | Reposo |
| A2 39.822 | ~167 | 543–1261; 267–980 | 0,954 | ρ 0,74 (89 pt) | +26 | 1,5 % | "Squircle", contenido borroso y refractado |
| A2 39.923 | ~268 | 504–1263; 184–946 | 1,009 | ~31 pt | 0 | — | Casi reposo |
| A3 48.535 | — | botón 140 × 160 | — | — | — | — | Botón pulsado, halo |
| A3 48.685 | ~34 | 912–1227; 287–621 | 0,42 | huevo, alto/ancho 1,06 | +21 | 0,4 % | Gota con punta hacia el botón |
| A3 48.815 | ~164 | 501–1263; 225–983 | 1,012 | ρ 0,52 (66 pt) | +13 | 8 % | Rectángulo muy redondeado, contenido ×1,08 |
| A3 48.830 | ~179 | 496–1265; 180–956 | 1,02 | 31 pt | −2 | 113 % | Ya nítido, algo grande |
| A3 48.878 | ~227 | 499–1263; 179–943 | 1,016 | 31 pt | −2 | — | Asentándose |
| A3 48.975 | ~324 | 502–1263; 182–943 | 1,005 | 31 pt | −1 | 100 % | Reposo |
| A4 62.803 | — | grupo 306 × 154 | — | — | — | — | Grupo pulsado, brillo extendido |
| A4 62.943 | ~9 | 1033–1211; 217–411 | 0,236 | huevo, 1,09 | ~0 | 3 % | Gota; cápsula ya no se ve |
| A4 63.093 | ~159 | 522–1259; 282–1013 | 0,979 | casi círculo | +32 | 1 % | Burbuja, borde refracta "continuación" |
| A4 63.138 | ~204 | 498–1263; 178–959 | 1,017 | ~31 pt | −2 | 100 % | Nítido, algo grande |
| A4 63.248 | ~314 | 500–1261; 182–957 | 1,012 | ~31 pt | −1 | — | Asentándose |
| A5 71.452 | — | grupo 317 × 158 | — | — | — | — | Grupo pulsado (×1,035), halo |
| A5 71.553 | ~7 | 1032–1215; 219–429 | 0,243 | huevo, 1,15 | ~0 | 1 % | Gota |
| A5 71.683 | ~137 | 617–1253; 398–1032 | 0,845 | **círculo** (r 302 px) | **+67** | 0,4 % | Burbuja baja y borrosa |
| A5 71.782 | ~236 | 495–1267; 231–999 | 1,025 | ρ 0,64 (82 pt) | +16 | 4 % | Rebasa, contenido refractado arriba y abajo |
| A5 71.802 | ~256 | 501–1267; 192–962 | 1,017 | ρ 0,34 (44 pt) | +2 | 63 % | Casi nítido |
| A5 71.825 | ~279 | 500–1267; 179–959 | 1,02 | ~30 pt | −2 | — | Borde de arriba 2 pt por encima |
| A5 71.858 | ~312 | 504–1267; 177–959 | 1,015 | 29 pt | −3 | 100 % | |
| A5 71.908 | ~362 | 510–1267; 178–958 | 1,007 | | −2 | | |
| A5 72.013 | ~467 | 510–1267; 184–956 | 1,00 | | 0 | | Reposo |

### Cierres

El inicio es desconocido. La columna "≈ t" es el tiempo que daría el muelle de cierre de Flutter para esa escala.

| Fotograma (s) | ≈ t | Caja | s | Forma | Deriva | Nit. / contraste | Qué se ve |
|---|---|---|---|---|---|---|---|
| C1 34.203 | — | panel | 1 | | | | Reposo |
| C1 34.472 | ~55 | 683–1250; 319–890 | 0,753 | r 65 pt (ρ 0,69) | **+39** | 1,5 % / 25 % | Encoge, cae, contenido fantasma |
| C1 34.590 | — | botón 137 × 136, arriba 182 | — | — | — | — | Botón de vuelta (1 px arriba) |
| C2 43.217 | ~95 | 832–1241; 294–716 | 0,543 | óvalo, ρ alta | +26 | 0,1 % / 17 % | Gota blanda |
| C2 43.265 | — | botón, arriba 179 | — | — | — | — | Botón 6 px arriba |
| C3 52.257 | — | panel | 1 | | | | Reposo |
| C3 52.297 | ~150 | 1031–1229; 180–450 | ~0,26 | **lágrima colgando del botón** | — | 5 % / 23 % | Puntos del "…" visibles arriba |
| C3 52.325 | — | botón, arriba 178 | — | — | — | — | Botón 7 px arriba; en su sitio a 52.425 s |
| C4 66.373 | — | panel | 1 | | | | Reposo |
| C4 66.488 | ~35 | 614–1255; 344–969 | 0,851 | r ~51 pt | **+49** | 2 % / 43 % | Encoge y cae |
| C4 66.573 | ~120 | 987–1229; 182–476 | — | **pera colgando de la cápsula** | — | — | Icono de Compartir borroso arriba |
| C4 66.595 | — | cápsula 279 × 162 | — | cápsula con bulto abajo | — | — | Vuelve estrecha y alta |
| C4 66.630–66.927 | — | 295 → 312 → 306 px | — | | sube 15 px y baja | — | Salpica +2 % y se asienta |
| C5 75.308 | ~45 | 670–1255; 352–921 | 0,777 | r 53 pt | **+50** | 1 % / 40 % | Encoge y cae |
| C5 75.423 | — | cápsula 310 × 136, arriba 179 | — | | | | De vuelta, 6 px arriba; reposo a 75.590 s |

---

## 6. Curvas

**Apple no publica los muelles del menú.** Lo único oficial:
- es un "pop" de la burbuja [Apple, 219];
- *"Instead of fading, Liquid Glass objects materialize in and out by gradually modulating the light bending and lensing"* [Apple, 219];
- los valores por defecto de las API, en [botones-vidrio-ios.md](botones-vidrio-ios.md#tiempos-y-muelles-en-un-solo-sitio).

| Canal | Curva | Compose | Fuente |
|---|---|---|---|
| Progreso de apertura `raw` | Muelle ω₀ = 17 rad/s, ζ ≈ 0,76 (k = 289; respuesta ≈ 0,37 s; +2,5 % de rebasamiento; ~420 ms) | `spring(dampingRatio = 0.76f, stiffness = 289f)` | [Tercero, trazado]. Coincide con la grabación: el ajuste de escala cuadra en A2–A5 con ±0,02 en la gota y en la burbuja, aunque en la grabación el tamaño llega a 1 unos 30–40 ms antes que el modelo (a ~160 ms medido 1,01 frente a 0,95) [Medido] |
| Tamaño al abrir | `s = s₀ + (1 − s₀)·raw^0,55`, con s₀ = lado del botón / lado del menú. Trazado: tamaño 0,37/0,58/0,77/0,90/0,99 a 33/67/100/133/167 ms | leer `raw` al dibujar y aplicar la potencia | [Tercero, trazado]; [Medido]: s 0,24 a ~7 ms, 0,42 a ~34, 0,85 a ~137, 0,95–0,98 a ~160–167 ms |
| Rebasamiento del tamaño | Medido 1,3–2,9 % (A3 1,6–2,0; A5 2,9) frente al 1,1 % que da `raw^0,55` | algo más vivo que el modelo | [Medido] |
| Deriva al abrir | `A·[S(t;24;0,6) − S(t;20;0,9)] / 0,2865`, pico a ~110 ms, se apaga del todo a 400 ms. A = 66 pt para ~250 pt, 56 pt para 520 pt y 12 pt para 104 pt (2 filas) | dos `Animatable` 0→1 con `spring(0.6f, 576f)` y `spring(0.9f, 400f)`; deriva = (a − b)/0,2865·A | [Tercero, trazado]. Medido: 67 pt a ~137 ms; 26–32 pt a ~160 ms (baja antes que el modelo, que da 46–51) |
| Radio al abrir | Círculo hasta ~140 ms; relaja a ρ₀ en ~145 ms con potencia 1,3 | función del tiempo transcurrido | [Tercero, trazado]; [Medido] parecido, ±40 ms |
| Contenido al abrir | Opacidad smoothstep entre 120 y 220 ms; σ 8 pt → 0 entre 130 y 230 ms; escala extra ×1,08 → 1 (medida) | capa propia, efecto en caché por pasos | [Tercero, trazado]; [Medido] nítido a 180–260 ms, ×1,08 a ~164 ms |
| Progreso de cierre `u` | 1 → 0 con ω₀ = 18 rad/s, ζ ≈ 0,86 (k = 324; respuesta ≈ 0,35 s) | `spring(0.86f, 324f)` | [Tercero, trazado] |
| Escala al cerrar | `0,2 + 0,8·u` alrededor del centro del botón; el suelo 0,2 baja hasta ~0,56 × lado del botón al final (cola fina) | | [Tercero, trazado]; [Medido] cuadra con las cajas |
| Deriva al cerrar | `49 pt·S(t;20;1)·(1 − S(t;24;1)) / 0,2047` (62 pt para menús de 521 pt) | `spring(1f, 400f)` y `spring(1f, 576f)` | [Tercero, trazado]; [Medido] 39–50 pt a s = 0,75–0,85 |
| Radio al cerrar | `ρ(s) = 1 − (1 − ρ₀)·s^2,2` | | [Tercero, trazado]; [Medido] ρ 0,69 a s = 0,75 |
| Contenido al cerrar | opacidad = u; σ = min(8 pt, 28·(1 − u)) | | [Tercero, trazado]; [Medido] borroso y tenue desde el primer fotograma encogido |
| Alto al cerrar (menús altos) | Tope `alto_botón + 400·u^1,1` pt: un menú alto vuelve como una gota de largo fijo (~109 pt a 150 ms) | | [Tercero, trazado] |
| Rebote del botón | `S(t;17;0,70) − S(t;18;1,0)`, pico a ~183 ms; empuje 5–16 px; compresión 0,965 | dos `Animatable` | [Tercero, trazado]; [Medido] reaparece 2,3 pt arriba y baja en ~100 ms |
| Cápsula al volver | Ensanche desde el centro con ω₀ = 13, ζ = 0,795, +1,6 % a ~400 ms | `spring(0.795f, 169f)` | [Tercero, trazado]; [Medido] −9 % → +2 % → reposo en ~330 ms |
| Contracción de la cápsula al abrir | ω₀ = 25, ζ = 0,94 | `spring(0.94f, 625f)` | [Tercero, trazado]; [Medido] ya no se ve a ~7 ms |

Conversión: stiffness = ω₀², dampingRatio = ζ. Si se fija `Animatable` en dp, el muelle es el mismo porque es adimensional en el progreso. `S(t; ω, ζ)` es la respuesta a un escalón de un muelle que parte de 0 en reposo.

---

## 7. Variantes

| Variante | Qué se sabe | Fuente |
|---|---|---|
| Botón de barra frente a botón suelto en el contenido | Solo se grabó el de barra. Apple dice en general que *"buttons fluidly morph into menus and popovers"*. La librería Flutter usa la misma física para `GlassMenu`, `GlassPullDownButton`, `GlassPopover` y `GlassContextMenu`. **Sin confirmar** en iOS para un `Menu` dentro del contenido (`.buttonStyle(.glass)`) | [Apple] Adopting Liquid Glass; [Tercero] |
| Botón dentro de un grupo (cápsula) | Se traga el **grupo entero** (Compartir también desaparece) y el menú crece desde el centro del "…". Al cerrar vuelve a la cápsula por su centro, que se reconstruye estrecha y se ensancha | [Medido] A4, A5, C4, C5 |
| Hacia abajo frente a hacia arriba | Solo se grabó hacia abajo. UIKit ordena los elementos según dónde sale el menú (`UIContextMenuConfiguration.ElementOrder.automatic`; no se pudo leer la página). Flutter: en una tira vertical, el menú *"covers its item with their edges aligned and grows away from the nearer of the top and bottom of the screen"*, y la deriva se multiplica por el sentido del recorrido (hacia arriba, cae hacia arriba). **Sin confirmar** | [Tercero] CHANGELOG #421 y código |
| Pulsación larga | `Menu(primaryAction:)`: tocar ejecuta la acción y el menú sale *"on a secondary gesture, such as on long press"*. Con UIKit, `UIContextMenuInteraction` *"animates your content to a new interface"* (menú contextual con vista previa: otro tipo de animación). La animación desde un botón con pulsación larga está **sin grabar** | [Apple] docs de `Menu` y `UIContextMenuInteraction` |
| Tocar y arrastrar (press-drag-release) | `showsMenuAsPrimaryAction` abre el menú al **bajar el dedo** (`touchDown`), lo que permite arrastrar hasta una fila y soltar. En la grabación, del brillo de la pulsación al menú pasan 0,3–1,1 s, pero XCUITest en CI es lento: no confirma si el `Menu` de SwiftUI en la barra se abre al bajar o al subir. Flutter implementa un "glide" (`glideTo`/`endGlide`) | [Apple] `showsMenuAsPrimaryAction`; [Tercero] |
| Menús anidados | Flutter: el padre retrocede a 0,971× y atenúa sus filas al 50 %; el submenú es una tarjeta con cabecera que repite el icono y el título de la fila, con chevrón hacia abajo; con Movimiento reducido, instantáneo. **Sin grabar** | [Tercero] CHANGELOG #386 |
| Movimiento reducido | *"Reduced Motion decreases the intensity of some effects and disables any elastic properties for the material"*. La librería Flutter hace la transición instantánea | [Apple] WWDC25 219; [Tercero] |
| Menú corto (1–2 filas) o largo | Flutter: la deriva baja a ~12 pt con 2 filas (104 pt); en menús altos el círculo se suelta antes (hold 70 ms) y el alto al cerrar se limita. **Sin grabar** | [Tercero, trazado] |
| Tema oscuro y "Tinted" | Los menús grandes *"don't flip from light to dark"* según el fondo. **Sin grabar** | [Apple] WWDC25 219 |

---

## 8. Lo que no se pudo confirmar

1. **El inicio exacto de cada animación y si abre al bajar o al subir el dedo.** Los tiempos de las tablas son estimados con ±20–30 ms.
2. **La apertura A1 no encaja.** Dos fotogramas, 30.528 y 30.540 s, enseñan la burbuja redonda exactamente en la caja final, sin deriva. Antes (30.473 s) y después (30.678 s) está ~80 pt más abajo. Las otras cuatro aperturas son monótonas. Posible explicación [Deducido]: Flutter dice que la deriva la pone un contenedor aparte (`MM1 TransformView`); un fotograma dibujado sin la transformación de ese contenedor daría justo esto. Además, la deriva de A1 (77–81 pt) es mayor que en las demás (≤ 67 pt): la primera apertura de la app pudo ir más lenta (composición en frío).
3. **El punto de 35 px de A1** (¿el resto del botón que se encoge hacia la gota?) solo sale en ese fotograma.
4. **La lente del vidrio en sí** (cuánta refracción del fondo hay al principio frente al reposo): sobre franjas lisas no se puede medir. Sí se ve que el borde refracta el **contenido del menú** con fuerza en la fase de burbuja y algo en la de rectángulo.
5. **Cuánto dura el cierre de verdad**: entre 150 y 280 ms. Hay pocos fotogramas y no se conoce el inicio.
6. **Errores conocidos de iOS** que pueden confundir:
   - etiqueta del `Menu` que se queda un instante como una pastilla negra al cerrarse con `glassEffectID` (foro 826863);
   - sombra recortada al encogerse un `Menu` (foro 819941; la respuesta propone `.compositingGroup()`).

   No se vieron en esta grabación.

---

## 9. Fuentes

**Apple**
- WWDC25 219, *Meet Liquid Glass*: <https://developer.apple.com/videos/play/wwdc2025/219/>. Burbuja que se abre, material más grueso en menús, materializar con la lente, Movimiento reducido.
- *Adopting Liquid Glass*: <https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass>. *"buttons fluidly morph into menus and popovers"*.
- `UIControl.showsMenuAsPrimaryAction`: <https://developer.apple.com/documentation/uikit/uicontrol/showsmenuasprimaryaction>. El menú sale con `touchDown`.
- SwiftUI `Menu`: <https://developer.apple.com/documentation/swiftui/menu>. `primaryAction`: menú con pulsación larga.
- `UIContextMenuInteraction`: <https://developer.apple.com/documentation/uikit/uicontextmenuinteraction>; `UIMenu`: <https://developer.apple.com/documentation/uikit/uimenu>.
- HIG: Menus <https://developer.apple.com/design/human-interface-guidelines/menus>, Pull-down buttons <https://developer.apple.com/design/human-interface-guidelines/pull-down-buttons>, Context menus <https://developer.apple.com/design/human-interface-guidelines/context-menus>, Materials <https://developer.apple.com/design/human-interface-guidelines/materials>. Ninguna describe la animación del menú.
- WWDC25 323 y 284 (contenedores, `glassEffectID`, unir y separar): ver [botones-vidrio-ios.md](botones-vidrio-ios.md#fuentes).
- Foros: <https://developer.apple.com/forums/thread/826863>, <https://developer.apple.com/forums/thread/819941>, <https://developer.apple.com/forums/thread/822541>.

**Terceros**
- `liquid_glass_widgets` (Flutter, MIT): <https://github.com/sdegenaar/liquid_glass_widgets>. Leídos: `docs/LIQUID_MORPH_ENGINE.md` (dos cuerpos: botón y plato; muelles; rebote), `lib/utils/liquid_morph_physics.dart` (todas las fórmulas de la sección 6, con los valores trazados en comentarios), `docs/POPOVER_BLUR_RAMP.md` (subir el desenfoque del fondo en 260 ms al abrir, por rendimiento) y `CHANGELOG.md` (PR #494, #453, #421, #386). Solo se toman comportamiento y números.
- Grabación propia: `32-vidrio-menu-de-barra.mp4` (CI de la rama `ios`, ejecución 45976616154).

---

## 10. Cómo trasladarlo a Android

Son propuestas; no se ha tocado el código. Siguen las reglas de rendimiento de CLAUDE.md: el progreso se lee al dibujar o al colocar, nunca en composición; nada de vidrio dentro de `glassSource`; la colocación va con `offset {}` o `layerBlock`.

### 10.1 Qué sustituye a `DropdownMenu`

Hoy `GlassMenu` (SongMenu.kt) es un `DropdownMenu` de Material 3: escala desde ~0,8 con fundido, sale debajo del ancla, sombra de 12 dp, esquinas de 22 dp y vidrio de Kyant (`vibrancy`, `blur(14 dp)`, `lens(24, 24)`).

Propuesta: un `MorphMenu` propio con dos modos de alojamiento y el mismo motor.

- **Menús de cabecera (⋮ de raíz y ⋮ + Compartir de álbum/playlist):** dibujar el panel en la **misma capa superpuesta de MainScreen** donde vive `GlassMoreGroup`, fuera de la página grabada.
  - Botón y panel comparten coordenadas y el botón se puede esconder sin ventanas de por medio.
  - El vidrio lee `LocalGlassBackdrop` con `rememberSharedBackdrop`, como ahora.
  - Debajo, una caja a pantalla completa, transparente, que consume los toques y cierra el menú. **Sin velo ni desenfoque**: iOS no oscurece nada [Medido].
  - Atrás (`BackHandler`) también lo cierra.
- **Menús de fila, de la hoja y de biblioteca** (`SongMenu`, `PlayMenu`, `NowPlayingSheet`, `Library.kt`): un `Popup` a pantalla completa con `PopupPositionProvider` en (0, 0) y `PopupProperties(focusable = true, clippingEnabled = false)`.
  - Dentro va el mismo `MorphMenu`, con la geometría calculada a partir de `positionOnScreen()` del ancla. Así ya lo hacen `GlassBackdrop.origin` y las piezas para los menús en otra ventana.
  - El `Popup` tiene que cubrir toda la ventana para que la burbuja pueda caer por debajo del panel final (deriva) sin recortarse.

### 10.2 Geometría (lo esencial: escalar alrededor del centro del botón)

- **Medir el contenido una sola vez a su tamaño final** W × H (ancho fijo de 240–292 dp como ahora; alto por intrínsecas o una medida previa). El panel final R se coloca con su esquina superior derecha sobre la del botón (o la izquierda, si el botón está a la izquierda). Es lo que hace iOS: el panel tapa el botón [Medido].
- **Pivote** P = centro del botón. Fracciones `fx = (P.x − R.left)/W` y `fy = (P.y − R.top)/H`. En la cabecera del teléfono dan ~(0,9; 0,08).
- **Todo por fotograma con transformaciones, sin cambiar el tamaño de diseño.**
  - Escala `s` con `transformOrigin = TransformOrigin(fx, fy)`.
  - `translationY = deriva` (positiva = hacia abajo; negativa si el menú se abre hacia arriba).
  - En el `drawBackdrop` de Kyant van en el `layerBlock`. `SharedBackdrop` ya deshace la escala del `layerBlock` al leer el fondo, así que el vidrio sigue leyendo lo que tiene detrás.
  - Si se cambiara el tamaño de diseño, el `RenderEffect` se reharía en cada fotograma (ver 10.7).
- **s₀** = lado del botón / W (40 dp / 260 dp ≈ 0,15). Con el pivote dentro del panel, el primer fotograma es un círculo del tamaño del botón desplazado abajo a la izquierda de él, igual que la gota de iOS [Medido].
- **Esquinas**: forma `{ RoundedRectangle(ρ(t) · min(W, H) / 2) }` leída al dibujar. Como el panel está escalado entero, ρ se aplica en coordenadas sin escalar y el radio visible ya sale proporcional. ρ₀ = 31 pt / 125 pt ≈ 0,25. Hoy, con 22 dp sobre ~260 dp, ρ₀ ≈ 0,17: subir a ~30 dp para copiar iOS es decisión del usuario.
- **El botón**: al empezar, su vidrio se apaga en ~50–80 ms.
  - Se puede usar el `phase` que ya tienen `GlassCircleButton`/`GlassMoreGroup` (`drawWithContent` + alfa) con escala hacia el pivote, como el "blob del botón que se encoge en el primer 40 %" de Flutter.
  - En la cápsula se apaga el grupo entero, también Compartir [Medido].
  - No se dibuja mientras el menú está abierto: el panel lo tapa.

### 10.3 Canales y curvas (todos leídos al dibujar)

Un estado `MenuMorph` con:
- `raw: Animatable` (0→1 con `spring(0.76f, 289f)` al abrir; 1→0 con `spring(0.86f, 324f)` al cerrar);
- un reloj (`withFrameNanos`) con los ms desde el inicio de la fase;
- dos parejas de `Animatable` para la deriva (abrir: `spring(0.6f, 576f)` − `spring(0.9f, 400f)`; cerrar: `spring(1f, 400f)`·(1 − `spring(1f, 576f)`)).

| Canal | Abrir | Cerrar |
|---|---|---|
| Escala `s` | `s₀ + (1 − s₀)·raw^0,55`; rebasa ~1–3 % | `0,2 + 0,8·u`, con suelo que baja a ~0,56·botón/W al final |
| Deriva (dp, hacia fuera del botón) | `A·(a − b)/0,2865`, A ≈ 60 dp (12 dp con 2 filas), apagada a 400 ms | `49 dp·a·(1 − b)/0,2047` |
| ρ (redondez) | 1 hasta 140 ms, luego a ρ₀ en 145 ms (potencia 1,3) | `1 − (1 − ρ₀)·s^2,2` |
| Contenido: alfa | smoothstep entre 120 y 220 ms | `u` |
| Contenido: desenfoque | 8 dp → 0 entre 130 y 230 ms | `min(8 dp, 28·(1 − u))` |
| Contenido: escala extra | 1,08 → 1 con el mismo smoothstep | — |
| Vidrio del panel | entero desde el primer fotograma (iOS no lo funde) | entero hasta u = 0,25; luego alfa `u/0,25` (la gota se disuelve en el botón) |
| Lente | más fuerte al principio, p. ej. `lens(36 dp → 24 dp)` con ρ | igual al revés |
| Sombra | `shadow = { Shadow(radius ≈ 24 dp, alpha ≈ 0,3) }` de Kyant, caída hacia abajo; ya plena en la burbuja | baja con u |

- **Contenido**: va **dentro** de la capa escalada (así crece con el vidrio, como en iOS) y además en su propia `graphicsLayer` con alfa, escala extra y `renderEffect` de desenfoque. Los efectos se guardan en caché por pasos de 2 px, como `ButtonPhase.blur`. Con alfa < 1 se usa `CompositingStrategy.ModulateAlpha` donde no haya desenfoque.
- **Refracción del contenido en el borde** (texto curvado en la burbuja), opcional:
  - copiar el truco de la lente de la barra de pestañas: grabar el contenido también en un `layerBackdrop` oculto (alfa 0) y que el vidrio del panel lea `rememberCombinedBackdrop(página, contenido)`;
  - solo durante la animación;
  - cuesta una capa más; si no compensa, quedarse con desenfoque y escala.
- **Rebote del botón al cerrar**:
  - al terminar el cierre, el botón vuelve con `phase = 1` y un `offset {}` de −2 dp (solo) o −5 dp (cápsula) que vuelve a 0 con `S(17; 0,7) − S(18; 1)`;
  - la cápsula, además, con su ancho de −9 % a +2 % y a 1 con `spring(0.795f, 169f)` (en `GlassMoreGroup` ya hay un `layout` que interpola el ancho; vale como palanca);
  - Flutter añade una compresión de 0,965 a ~183 ms.
- **Gota y cuello**: iOS une botón y panel con metabolas. Kyant no hace uniones de formas.
  - Versión barata: sin cuello. El botón se apaga al abrir y reaparece al final del cierre, cuando el panel ya es pequeño y está encima. Con s₀ la gota ya sale pegada al botón.
  - Si el usuario quiere el cuello: una forma propia (`Shape` con un `Path` de dos círculos unidos por tangentes) solo en el último tramo del cierre.
- **Interrupciones**: abrir a mitad de un cierre (y al revés) debe partir del valor actual de `raw`, sin saltos. Flutter adelanta los relojes de radio, contenido y deriva en proporción (`openStartProgress`/`closeStartProgress`).

### 10.4 Selección y gestos

- Tocar una fila: ejecutar y cerrar con el mismo cierre. **Sin grabar** si iOS cierra distinto al elegir.
- Tocar y arrastrar: abrir con `ACTION_DOWN` y seguir el dedo con resaltado de fila; al soltar sobre una fila, ejecutarla. Encaja con `showsMenuAsPrimaryAction` [Apple]. Requiere que el gesto empiece en el botón y siga en el `Popup`/capa: más fácil en la capa de MainScreen.

### 10.5 Modo rendimiento y animaciones del sistema

- Con `Appearance.lite` o con las animaciones del sistema apagadas (`Settings.Global.ANIMATOR_DURATION_SCALE == 0` o "Quitar animaciones"):
  - sin deriva, sin cambio de lente ni desenfoque del contenido;
  - escala 0,95 → 1 y fundido de 150 ms, o instantáneo;
  - es lo que pide Apple con Movimiento reducido (*"disables any elastic properties"*).
- El panel en modo rendimiento sigue opaco, como hoy.

### 10.6 Dónde se aplica

| Sitio | Ancla | Notas |
|---|---|---|
| ⋮ de raíces (`ConnectionMenu`) y ⋮ + Compartir (`PlayMenu`) en MainScreen | `GlassMoreGroup` | Primer candidato: es el caso grabado. Con Compartir visible se apaga la cápsula entera |
| "…" y menú del equipo de la hoja (`NowPlayingSheet`) | círculos planos | La hoja graba su propio fondo y lo da por `LocalGlassBackdrop`. El menú del equipo está centrado sobre su botón (`offset −118 dp`) y se abre hacia arriba: probar la deriva hacia arriba |
| Menú de fila (`SongMenu`, `Library.kt`) | "…" de cada fila | En iOS el menú de una fila es otro tipo (menú contextual con vista previa). Para el "…" de fila vale el mismo motor; sin grabar en iOS |

### 10.7 Riesgos de rendimiento

- **El panel es una pieza de vidrio grande** (~260 × 250 dp) y es caro: desenfoque de Kyant + lente + resalte. Cambiarle el tamaño de diseño en cada fotograma rehace su `RenderEffect` y su desenfoque. Por eso todo debe ir por `layerBlock` (escala y traslación) y la forma por la lambda `shape`.
  - Hay que comprobar con `bench` + `gfxinfo framestats` si `drawBackdrop` rehace el efecto cuando solo cambia la escala del `layerBlock`.
  - En `LiquidBottomTabs`, la lente arrastrable hace exactamente eso (`layerBlock` con escala por fotograma) y CLAUDE.md la mide en ≈ 0,7 ms.
- **Cambiar los parámetros de `lens()` por fotograma** recrea el efecto, como hace la demo de Kyant con `pressProgress`. Opciones: dejar la lente fija o cuantizarla a 3–4 pasos.
- **Desenfoque del fondo**: la librería Flutter lo sube de 0 a su valor en 260 ms al abrir. Lo hace solo por rendimiento: los primeros fotogramas son los más caros y los que más se ven. Aquí valdría lo mismo si `blur()` cuantizado en pocos pasos no rehace demasiados efectos; medirlo.
- **Contenido con desenfoque**: es una capa del tamaño del menú con `RenderEffect`. En caché por radio, y nulo en cuanto llega a 0, que es casi todo el tiempo en reposo.
- **Capa a pantalla completa** para recoger los toques: sin dibujo (no debe tener `background`). Si el `Popup` añade otra ventana, el vidrio sigue leyendo la capa principal por `positionOnScreen`, como ya pasa.
- **Nunca** dibujar el panel dentro de la capa `glassSource`: provoca recursión de HWUI y SIGSEGV (CLAUDE.md, menús de vidrio).
- Mientras el menú está abierto encima de una portada animada, el vidrio se repinta a la cadencia del vídeo. No es nuevo, pero el panel es grande.
- Medir abrir y cerrar con toques inyectados en rondas alternas, con la versión de `DropdownMenu` como base: vsyncs perdidos en los primeros 450 ms e hilo de render p50.

### 10.8 Orden sugerido

1. `MorphMenu` en la capa de MainScreen para el ⋮/⋮ + Compartir:
   - escala alrededor del centro del botón con `raw^0,55`;
   - ρ de círculo a ρ₀;
   - contenido con alfa y desenfoque;
   - botón que se apaga y vuelve;
   - sin deriva ni cuello.
2. Deriva y rebote del botón y de la cápsula.
3. Lente más fuerte al principio y sombra más profunda, si la medida lo permite.
4. Los demás menús con el `Popup` a pantalla completa.
5. Tocar y arrastrar.

Comprobar grabando el teléfono en claro y oscuro, y comparando fotograma a fotograma con esta grabación: caja, deriva y radio por tiempo.

---

## 11. Grabaciones que faltan (para la sesión de iOS, en el simulador de CI)

Para todas:
- Mismo `GlassLab`.
- **Instrumentar en vez de fiarse del vídeo.** Un `CADisplayLink` que en cada fotograma recorra las ventanas, encuentre la vista del menú (la de mayor área nueva tras el toque, o por clase: `_UIContextMenuView`, `_UIMorphAnimationContainerView` o `MagicMorphView`, según la librería Flutter) y anote en el registro (`-demoLogFrames`):
  - `CACurrentMediaTime()`;
  - el `frame` de su `layer.presentation()` en coordenadas de ventana;
  - `cornerRadius`, `transform` y `opacity`.
- Anotar también los toques: subclase de `UIWindow` que registre `sendEvent` con su fase (began/ended) y su tiempo.
- Así se conocerán el inicio exacto, si abre al bajar o al subir el dedo, y las curvas sin depender de los pocos fotogramas del vídeo.

1. **Lo mismo que `testGlassLabMenu`, pero instrumentado y a cámara lenta.**
   - Poner `layer.speed = 0.1` en todas las ventanas de la escena, también en las que aparezcan después (observar `UIWindow.didBecomeVisibleNotification`). Si la animación no lo respeta, probar la opción "Slow Animations" del simulador.
   - 3 aperturas y cierres en la raíz y 2 en la página empujada, tocando fuera para cerrar.
   - Sirve para ver la gota, el punto de A1, el cuello del cierre y el rebote con decenas de fotogramas.
2. **Fondo de prueba para la lente**: el mismo menú sobre un tablero de ajedrez fino o líneas finas de alto contraste (en vez de franjas lisas), para medir la refracción del borde y del interior al principio frente al reposo, y el desenfoque del fondo dentro del panel. Una vez en claro y otra en oscuro.
3. **`Menu` en un botón del contenido** (`.buttonStyle(.glass)` o `.glassEffect(.regular.interactive())`) en tres sitios:
   - centro de la pantalla;
   - abajo a la izquierda, a ~120 pt del borde inferior, para que abra **hacia arriba**: ver si la deriva va hacia arriba;
   - arriba a la izquierda, para que crezca hacia la derecha.
4. **Pulsación larga**: `Menu(primaryAction:)` en la barra; `press(forDuration: 0.8)`.
5. **Tocar y arrastrar**: `XCUICoordinate.press(forDuration: 0.05, thenDragTo: <coordenada de la 3.ª fila>, withVelocity: .slow, thenHoldForDuration: 0.5)`. Ver cuándo sale el menú respecto al toque, cómo se resaltan las filas al pasar y cómo se cierra al soltar sobre una fila. Comparar con **tocar una fila** (cierre por selección) frente a tocar fuera.
6. **Submenú**: un `Menu` dentro del `Menu` (por ejemplo "Ordenar por ›" con tres opciones). Abrirlo, volver atrás y cerrar todo.
7. **Movimiento reducido** activado (Ajustes › Accesibilidad › Movimiento › Reducir movimiento, desde la prueba de UI como en `testTintedGlass`). Repetir 1.
8. **Menú corto (2 filas) y largo (10 filas)** en el mismo botón, para la deriva y el radio según el alto.
9. **Interrupción**: tocar el botón otra vez durante la apertura (a ~100 ms) y tocar fuera durante la apertura, para ver la continuidad al invertir.
10. **Menú contextual de una fila de lista** (`.contextMenu` con vista previa), para tener la referencia de los menús de fila de la app, que en iOS no salen de un botón.
11. Si se puede, **un iPhone real** cuando el usuario lo tenga (iPhone 18 Pro Max), grabando a 120 fps con la grabación de pantalla del sistema: el simulador dibuja por software y las capturas de iPhone vienen en Display P3 (convertirlas a sRGB antes de medir colores).
