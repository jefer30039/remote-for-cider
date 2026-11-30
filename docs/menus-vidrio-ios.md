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

> **Nota (2026-11-28):** la deriva, los muelles, la duración del cierre y cómo vuelve el botón quedan corregidos con la sonda por fotograma en la [sección 12](#12-medidas-con-la-sonda-2026-11-28).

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

> Deriva real ≈ 36 pt (las de 67–81 pt eran un artefacto del simulador) y contenido que no encoge: ver §12.2 y §12.3.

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

> Muelle, duración real (~230 ms hasta el tamaño del botón) y rebote del botón medidos en §12.4.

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

> Varias curvas de esta tabla quedan sustituidas por las medidas del §12 (apertura `spring(0.75, 321)` lineal desde 18 pt, deriva 36 pt, cierre `spring(0.8, 165)`); resumen en §12.7.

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

> Hacia arriba, pulsación larga, pulsar y arrastrar, submenú y menús de 2 y 10 filas, medidos en §12.5 y §12.6.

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

> Los puntos 1, 2, 3 y 5 quedan resueltos en §12.1, §12.4 y §12.5.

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

> Los valores de esta sección se actualizan en §12.8 (Ajustes para MorphMenu).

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

---

## 12. Medidas con la sonda (2026-11-28)

Material: `~/cider-remote-ios-capturas/2026-11-28-menus-vidrio/` (simulador de iOS 27, iPhone 18 Pro Max, ventana de 440 × 956 pt). La sonda (`menus-sonda.log`, `iosApp/RemoteForCider/MenuProbe.swift` en la rama `ios`) anota en cada fotograma el `frame` de `layer.presentation()` de las vistas del menú y los toques. Guiones de análisis en `/tmp/sonda/scripts/` (volátil): `parse.py`, `episodes.py`, `fit2.py`, `drift*.py`, `close*.py`, `bdrift.py`, `content.py`, `chk.py`, `tab.py`. Se analizaron 47 episodios (24 aperturas y 23 cierres) de 9 pruebas.

En esta sección las medidas en pt de iOS se pasan tal cual a dp en Android. El panel de la prueba mide 250 × 249 pt y el nuestro, 260–290 dp: es la misma escala.

### 12.1 Qué mide la sonda y qué no

| Hecho | Consecuencia |
|---|---|
| **La cámara lenta no funcionó.** Con `layer.speed = 0.1` en las ventanas, las curvas de la prueba `lento` duran lo mismo que las demás (por ejemplo, los cierres coinciden fotograma a fotograma con los de `tablero-claro`), y el vídeo 40 tampoco va más lento. Las animaciones del menú no dependen de la velocidad de la capa de la ventana | **No hay que dividir entre 10.** Todos los tiempos de esta sección son reales |
| El menú está hecho de dos `MagicMorphView`. **A** es el panel (la gota que crece) y **B** es el vidrio del botón. El `frame` de cada uno **es la forma visible**: se comprobó superponiendo el rectángulo de la sonda a los fotogramas del vídeo. La gota visible es la unión de A y B (metabolas). En reposo, `_UIContextMenuView` sustituye a A | Las curvas de tamaño y posición de la sonda son las de la forma que se ve. El radio de esquina **no** sale en la sonda (`cornerRadius` = 0 siempre): se midió aproximadamente en el vídeo |
| **Artefacto del simulador.** El primer fotograma de cada apertura enseña A a tamaño final, desplazado **80 pt en el sentido de apertura** (40 pt en el menú de 2 filas), y B ya convertido en punto. Es el valor del modelo antes de añadir la animación y en el vídeo no aparece nunca. Cuando el hilo principal se queda colgado al construir el menú (de 150 a 800 ms en el simulador), la presentación se queda en esa posición +80 hasta que el hilo vuelve, y entonces salta o se corrige con un muelle | Es la explicación de la **apertura A1 del §8.2**, del "punto de 35 px" del §8.3 (que en realidad es B) y de las derivas de 67–81 pt del §3 y del §5. Para medir solo valen las aperturas **limpias**, sin el cuelgue, que son los episodios 2, 6, 10, 12, 14, 16, 18, 23, 25, 29, 31, 33, 35, 41 y 45 |
| El tiempo del vídeo no es fiable en los cierres. Durante un cierre el simulador entrega 2–4 fotogramas en 50 ms de vídeo que corresponden a ~200 ms de sonda | Para los tiempos manda la sonda. El vídeo solo sirve para el aspecto: radio, contenido, vidrio y tablero |
| Tope de 10 vistas por fotograma | En los episodios analizados siempre estaban las dos `MagicMorphView`. El contenido (filas) nunca se registró, así que su opacidad y su desenfoque salen solo del vídeo |
| Retraso entre el toque y el inicio de la animación: de 160 a 420 ms tras bajar el dedo en las aperturas, y de 50 a 160 ms tras levantarlo en los cierres | Es el coste del simulador al construir el menú. **No es representativo** de un iPhone. Los tiempos "desde el inicio" de abajo se cuentan desde t₀, el inicio ajustado de la animación |

### 12.2 Abrir: un solo muelle, interpolación del rectángulo y deriva aparte

**Modelo [Medido].** Con un progreso `p` (muelle de 0 a 1):
- `ancho(p) = 18 + (W − 18)·p`;
- `alto(p) = ancho(p) · (1 + (H/W − 1)·p)`: la forma empieza redonda y su proporción pasa a la final con el mismo `p`;
- `centro_x(p) = botón_x + (panel_x − botón_x)·p`;
- `centro_y(p) = botón_y + (panel_y − botón_y)·p + D(t)`.

Es decir, el rectángulo se interpola linealmente entre un círculo de 18 pt centrado en el botón y el panel final, y en el eje del sentido de apertura se añade una deriva D(t).

| Canal | Medida | Ajuste | Antes |
|---|---|---|---|
| `p`: ancho y alto de A | **ζ = 0,750, ω₀ = 17,92 rad/s** (en UIKit, `response` 0,35 s y `dampingFraction` 0,75). Parte de **18 pt**, error cuadrático 0,14 pt en 8 aperturas. Lo mismo en el menú de 2 filas (ancho), en el de 10, en el submenú y en los botones del contenido | `spring(dampingRatio = 0.75f, stiffness = 321f)` | [Tercero] `spring(0.76, 289)` con `raw^0,55` desde el lado del botón. **Corregido:** no hay potencia y se parte de 18 pt, no del tamaño del botón |
| Rebasamiento | p máx. **1,028 a 265 ms**. p cruza 1 por primera vez a 205 ms y queda a menos de 0,005 de 1 desde 400 ms | — | §3 (1,3–2,9 %): confirmado |
| Centro x | Exactamente lineal en p, de botón_x a panel_x (error 0,03 pt). Sin deriva lateral (< 1 pt) | — | §6 "escalado alrededor del centro del botón": casi. El punto fijo real de la homotecia queda en (0,94; 0,06) del panel, no en (0,91; 0,09) |
| Proporción | `alto/ancho = 1 + (H/W − 1)·p`, comprobada con 2 filas (H/W = 0,42) y 10 filas (1,76) con error ≤ 1 pt | — | Nuevo |
| **Deriva D(t)** | Va en el **sentido de apertura** (hacia abajo si el menú abre hacia abajo; **−37/−38 pt, hacia arriba**, en el botón de abajo a la izquierda). Pico **36 pt de media** (30–43 en 8 aperturas de 4 filas; 23 pt con 2 filas, 31 con 10) a **110 ms**. Cruza 0 a 280 ms, baja a −1,7 pt a 340 ms y es 0 a ~520 ms | Forma de Flutter `S(t; 0,6; 24) − S(t; 0,9; 20)` normalizada por 0,2865: error cuadrático 0,7 pt | [Tercero] A = 60–66 pt y 12 pt con 2 filas. **Corregido: A ≈ 36 pt.** La forma queda [Medido]. Con 2 filas son 23 pt, no 12 |
| Botón B | De círculo de 44 pt en el botón a **punto de 11 pt** (8,6 pt en botones del contenido) en `botón + 0,25·(centro_panel − botón)`, con el mismo `p` (centro: error 0,03 pt; tamaño ≈ lineal en p). Desde p ≈ 0,5 queda tapado por el panel | — | §3 Fase 1 "el botón ya no se ve" y el "punto de 35 px": es B encogiéndose. La unión de A y B es la "gota con forma de huevo cuya punta mira al botón" |
| Icono del botón (`UIKitCorePlatformViewHost`) | Al tocar, × 1,08 (36 → 38,8). Luego baja a 34 (× 0,94) hacia los 100 ms y vuelve a 36,6 → 36 hacia los 300–450 ms. Queda tapado por el panel | — | Nuevo, poco visible |

Tabla de referencia (t desde t₀):

| t (ms) | 0 | 33 | 50 | 67 | 100 | 133 | 167 | 200 | 233 | 267 | 300 | 400 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| p iOS | 0 | 0,13 | 0,25 | 0,39 | 0,63 | 0,81 | 0,93 | 0,995 | 1,022 | 1,028 | 1,024 | 1,005 |
| ancho iOS (W = 250) | 18 | 48 | 77 | 108 | 164 | 206 | 234 | 249 | 255 | 257 | 256 | 251 |
| ancho nuestro (`raw^0,55`) | 38 | 104 | 133 | 159 | 197 | 222 | 238 | 247 | 251 | 253 | 253 | 251 |
| D iOS (A = 36) | 0 | 9,5 | 18 | 26 | 35 | 34 | 25 | 15 | 7 | 1,6 | −0,7 | −0,5 |
| D nuestra (A = 60) | 0 | 16 | 30 | 44 | 59 | 57 | 42 | 25 | 12 | 3 | −1 | −1 |

Nuestro panel crece el doble de deprisa al principio (a 33 ms, 104 frente a 48) y rebasa menos (1,1 % frente a 2,8 %).

**Radio de las esquinas** [Medido, aproximado, en el vídeo, ±0,1 en ρ = r / (lado/2)]:

| p | ρ |
|---|---|
| ≤ 0,45 (≤ 75 ms) | ≈ 1, círculo |
| 0,79 (~130 ms) | ≈ 0,6, "squircle" |
| 0,95 (~175 ms) | ≈ 0,4 |
| ≥ 1 (~205 ms) | ρ₀, unos 31 pt (§2) |

Encaja con `ρ = ρ₀ + (1 − ρ₀)·(1 − smoothstep(0,55; 1,0; p))`. El cuadrado se completa al llegar a tamaño completo, unos 60 ms antes de lo que daba Flutter (ρ₀ a 285 ms).

### 12.3 Contenido, lente y fondo al abrir

| Qué | Medida | Antes |
|---|---|---|
| Tamaño del contenido | **No se escala con la gota.** Las filas van a su tamaño final o algo más, **acompañan al centro de la gota** (a p = 0,79 están desplazadas +19 pt en x y +6 pt en y, como el centro de A) y la forma las recorta. Al acercarse al final hay lente de aumento: × 1,02 a p = 0,79, × 1,06 a p = 0,9 y **× 1,10 a p = 0,96 (~180 ms)**. En la fase de burbuja, el borde curva y refleja el texto. Con el hilo colgado se vieron aumentos de hasta × 1,6 | [Tercero]/§3: "se escala con él" y "× 1,08". **Corregido:** el contenido no encoge con la gota |
| Visibilidad | Borroso pero ya presente a p ≈ 0,4 (~70 ms). Contraste claro a p ≈ 0,8 | Nuestro alfa empieza a 120 ms: tarde |
| Nitidez (varianza del laplaciano respecto al reposo, 3 aperturas) | 0–4 % hasta p = 0,95 (~175 ms); 26–80 % a p ≈ 1,01 (~210 ms); ≥ 100 % a ~230 ms (el aumento hace que pase del 100 %). **El enfoque va en ~40 ms, de ~175 a ~215 ms** | Flutter, 130–230 ms: empieza antes y es más lento que iOS |
| Fondo dentro del vidrio (tablero de 6 pt) | Contraste del tablero dentro de la gota: **22–25 %** con la gota de 65–120 pt (σ ≈ 3,3 pt); 5 % a 210–225 pt (σ ≈ 4,7); 1–2 % a ~246 pt; 0,5 % en reposo (σ ≥ 6 pt; cota inferior: el §2 estimaba ~20 pt). **El desenfoque del fondo sube mientras crece**: al principio el tablero se transparenta | Confirma el aumento progresivo del desenfoque de Flutter (`POPOVER_BLUR_RAMP`), que antes era [Tercero] |
| Velo | En claro, **completo desde el primer fotograma**: luminancia media dentro de 202–203 sobre un tablero de media 126, es decir, un velo blanco de ~0,55–0,65. En oscuro, 102–116 en la gota frente a 114–117 en reposo: algo más oscuro que la media del fondo | Nuevo |
| Borde en reposo | Línea fina de 1 pt: oscura en el borde derecho (47/255 en claro y 39 en oscuro) y brillante abajo en oscuro (224) | Nuevo |
| Sombra en reposo (cociente de luminancia sobre el tablero) | Claro: 0,94 a 6–8 pt por debajo, 0,96 a 16, 0,98 a 22 y 0,99 a 30; por el lado, 0,96 a 6 y 0,98 a 17. Oscuro, más marcada: 0,91 a 8 pt por debajo, 0,95 a 17 y 0,97 a 25; por el lado, 0,88–0,90 pegada al borde y 0,95 a 12 | Confirma el §2 |

### 12.4 Cerrar

**Modelo [Medido].** Con un progreso `q` (muelle de 0 a 1):
- A pasa del rectángulo final a un **círculo de 18 pt en el centro del botón**, también interpolado linealmente en q y en ambos ejes;
- en el eje de apertura se suma una deriva;
- B vuelve del punto al botón con el mismo q y con un rebote en sentido contrario.

| Canal | Medida | Ajuste | Antes |
|---|---|---|---|
| `q`: ancho de A | **ζ = 0,80, ω₀ = 12,84 rad/s** (`response` 0,49 s). Error cuadrático 0,2 pt en 10 cierres. Es el mismo con 2 filas, 10 filas, submenú, botones del contenido y al elegir una fila | `spring(dampingRatio = 0.8f, stiffness = 165f)` | [Tercero] `spring(0.86, 324)` con escala 0,2 + 0,8u. **Corregido** |
| Tamaño final de A | 18 pt. Con menús más altos que anchos, 18·W/H (10 filas: 10 pt). Rebasa a 14,5 pt a 408 ms y vuelve a 18 hacia los 620 ms, dentro del botón | — | Flutter usaba suelo 0,2·W. **Corregido:** se reduce a un punto dentro del botón |
| Tiempos | A llega al tamaño del botón (44) a **226 ms** y a 18 pt a 324 ms. Tabla: ancho 216 a 50 ms, 155 a 100, 99 a 150, 59 a 200, 29 a 267 y 21 a 300 | — | §4 "150–170 ms visibles": el vídeo comprimía el tiempo. El cierre visible dura ~230 ms hasta que la gota se mete en el botón |
| Deriva de A | En el sentido de apertura (hacia arriba en el menú que abre hacia arriba). Pico **50 pt de media** (36–52; 25 con 2 filas y 50 con 10) a **70 ms**. 10 pt a 200 ms, 1 pt a 300 ms. Sin rebasamiento | Fórmula de Flutter `S(t; 1; 20)·(1 − S(t; 1; 24))/0,2047`: error cuadrático 0,8 pt | [Tercero] A = 49: **confirmado [Medido]** |
| B (botón) | Tamaño de 11 a 44 pt, con rebasamiento a 44,5 (+1 %). Centro del punto al botón, con el mismo muelle q (error 0,04 pt) | `spring(0.8f, 165f)` | Nuevo: el botón **crece** de vuelta, no reaparece de golpe |
| Rebote de B | **Hacia el lado contrario a la deriva** (hacia arriba en la barra): −15 pt de media (12–20) respecto a su trayectoria lineal, pico a **180 ms**, 0 a ~480 ms. En absoluto, el centro del botón sube **~9 pt** (5–15) por encima de su sitio hacia los 200 ms. El vídeo lo confirma: el borde superior del botón sube 11 pt y baja en ~170 ms | Forma de Flutter `S(t; 0,70; 17) − S(t; 1,0; 18)` normalizada por 0,1397: error cuadrático < 0,6 pt | [Tercero] "pico a ~183 ms, 5–16 px": **confirmado y medido en pt**. En el §4 se vio 2,3 pt porque el vídeo tenía pocos fotogramas |
| Contenido | En el vídeo: a ~55–75 ms (A al 75–85 %) ya está borroso (nitidez 1–2 %) y al 25–40 % de contraste. El vidrio grande se ve aclarado y sin contenido; al final, la unión de A (cayendo) y B (creciendo) forma la "lágrima" | — | §4 confirmado. Tiempos aproximados |
| Elegir una fila frente a tocar fuera | **Idéntico** (episodio 24 frente a 26 y 28: mismo muelle, deriva 50 pt y rebote) | — | §10.4 "sin grabar": resuelto |

### 12.5 Gestos

| Qué | Medida |
|---|---|
| **El menú abre al levantar el dedo**, no al bajarlo. Con `press(forDuration: 0.05, thenDragTo:)`, XCUITest mantuvo el dedo ~380 ms y luego lo arrastró hasta la 3.ª fila (dos veces): **no se abrió ningún menú**. La sonda tenía fotogramas continuos y el botón solo enseñó el estado pulsado. En los toques normales, la animación empezó 160–300 ms después de bajar el dedo y ≥ 110 ms después de levantarlo | [Medido] en el simulador con toques sintéticos. Corrige el §7/§10.4, que suponía `touchDown` como `showsMenuAsPrimaryAction` de UIKit. **No hay "pulsar y arrastrar hasta una fila"** en el `Menu` de SwiftUI de la barra |
| Botón pulsado y mantenido | El vidrio del botón crece de 36 a **49 pt (× 1,36)** y sigue un poco al dedo (~2 pt). Al soltar fuera, rebota: 32,5 (× 0,90) a ~230 ms, 37 (× 1,03) a ~420 ms y 36 a ~570 ms |
| `Menu(primaryAction:)` con pulsación larga | El menú arranca a **~0,5 s** de mantener (el hilo se cuelga justo ahí, a 0,46–0,50 s), **antes de soltar**. Mientras, el botón crece a 50 pt (× 1,39). La animación es la misma que la del toque. El panel se alinea con el borde izquierdo del botón (botón a la izquierda de la barra) |
| Interrumpir la apertura | **Sin datos.** En la prueba `interrumpir` solo se registró el primer toque, y el vídeo 45 no enseña ni la interrupción ni el menú contextual |

### 12.6 Variantes

| Variante | Medida |
|---|---|
| Botón `.glass` en el centro (cápsula de 115 × 34) | El panel queda **centrado en x sobre el botón** y con el **borde superior en el del botón** (460 frente a 461): lo tapa y abre hacia abajo. La cápsula B se encoge a un punto de 8,6 pt (pasa por 64 × 28 y 35 × 21) en botón + 0,25·(centro del panel − botón). Deriva +41 pt. Círculo final del cierre: 17,2 pt |
| Abajo a la izquierda | **Abre hacia arriba**: borde inferior y borde izquierdo alineados con los del botón (853,3 y 25,3 frente a 26,3). **Deriva hacia arriba**, −37/−38 pt a 110 ms, y en el cierre −40/−48 pt. Confirma el [Tercero] del §7 |
| Arriba a la izquierda | Arriba y a la izquierda alineados con el botón; crece hacia la derecha y abajo. Deriva +28/+43 pt |
| Página empujada (⋯ + Compartir) | La misma curva para A (deriva 43 pt). B sale de la cápsula de 101 × 44 y se reduce al punto (pasa por 84 × 42, 52 × 33 y 32 × 25). Al cerrar, B vuelve a la cápsula de 101 × 44 |
| 2 filas (250 × 104) | Ancho con el mismo muelle y alto según la fórmula de la proporción (al principio redonda: 28 × 27). Deriva 23 pt al abrir y 25 al cerrar. Radio de reposo parecido (~30 pt) |
| 10 filas (250 × 440) | La proporción pasa de ~1,1 a 1,76 con p (en la gota, 54 × 62; a mitad, 116 × 156). Deriva 31 pt al abrir y 50 al cerrar. Círculo final del cierre: 10 pt |
| Submenú ("Ordenar por") | **Se despliega dentro del mismo panel**: `_UIContextMenuView` crece en alto de 291 a 428 pt hacia abajo (el borde superior baja 3 pt y vuelve). El submenú es una tarjeta de vidrio que tapa la parte de abajo del padre, unos 8 pt más ancha por la izquierda, con cabecera (icono, "Ordenar por" en negrita y chevrón hacia abajo) y separador. Las filas del padre se atenúan a ~50 %. Desplegar: ~500 ms, aprox. ζ 0,85 y ω₀ 9,6 (ajuste flojo, error cuadrático 1 pt). Plegar (tocando la cabecera): **ζ 1,0, ω₀ 15,75** (`spring(1f, 248f)`), sin rebasamiento. Confirma lo esencial del §7 |

### 12.7 Lo que corrige de las secciones anteriores

1. **§1.4, §3 Fase 2, §5 y §6 (deriva al abrir de 25–80 pt, A = 60–66).** Las derivas grandes eran el artefacto del simulador (+80 pt con el hilo colgado). La deriva real es de ~36 pt, con la forma de Flutter. → [Medido]
2. **§6 (tamaño al abrir `raw^0,55` con `spring(0.76, 289)` desde el lado del botón).** Es un muelle lineal (0,75; 321) desde 18 pt, con el rectángulo interpolado. → [Medido]
3. **§6 (cierre `spring(0.86, 324)`, escala 0,2 + 0,8u y vidrio que se disuelve).** El cierre usa el muelle (0,80; 165) hasta 18 pt dentro del botón. B crece de vuelta y rebota ~15 pt hacia el lado contrario. → [Medido]
4. **§8.1 (¿abre al bajar o al subir?).** Al subir; arrastrar no lo abre. → [Medido], en el simulador
5. **§8.2 y §8.3 (A1 y el punto de 35 px).** Explicados: cuelgue del hilo y botón B.
6. **§8.5 (cuánto dura el cierre).** La gota llega al tamaño del botón a 226 ms y a 18 pt a 324 ms; el botón se asienta a ~480 ms.
7. **§3 (contenido "escalado con el vidrio" y × 1,08).** El contenido no encoge: va a tamaño final con lente (× 1,10 a ~180 ms), sigue al centro de la gota y la forma lo recorta.
8. Se confirman [Medido] la deriva del cierre (49–50 pt), el rebote del botón (~183 ms), la deriva en el sentido de apertura, el aumento progresivo del desenfoque del fondo y la ausencia de oscurecido del resto de la pantalla.

### 12.8 Ajustes para MorphMenu

> **Descartado en parte por el usuario (2026-11-28, commit 29a8a99).** Con las dos gotas de iOS (el botón que encoge a 11 dp y el panel que nace de 18 dp) el vidrio pequeño no se distinguía sobre fondo claro y al usuario le parecía que el menú "desaparece unos momentos". Pidió que **el botón cambie de forma sin dejar de verse**: en la app el vidrio es una sola forma que va del rectángulo del botón al del panel y vuelve a él, con sombra todo el recorrido, en **todos** los menús de vidrio y con esquinas de 31 dp. Se conservan los muelles (abrir `spring(0.75, 321)`, cerrar `spring(0.8, 165)`) y la caída. Los puntos 1, 3 y 4 de abajo (gota de 18 dp y botón como segunda gota) no se aplican; el resto sirve como referencia. Ver CLAUDE.md, "Menús de vidrio".


Ordenados por cuánto se notan. Todo se lee al dibujar o al colocar, como ahora. ms = desde que empieza la animación.

1. **Muelle y forma de crecer.** Hoy hay escala `s₀ + (1 − s₀)·raw^0,55` con `spring(0.76f, 289f)`, más el "held".
   - Cambiarlo por `p.animateTo(1f, spring(dampingRatio = 0.75f, stiffness = 321f))` y `w = 18.dp + (W − 18.dp)·p`, `h = w·(1 + (H/W − 1)·p)`.
   - Con el `layerBlock`: `scaleX = w/W`, `scaleY = h/H`, `transformOrigin = Center`, `translationX = (botón.x − panel.cx)·(1 − p)` y `translationY = (botón.y − panel.cy)·(1 − p) + D`.
   - Así sobra el "held". El punto de partida es un círculo de 18 dp centrado en el icono.
   - Por qué: error de 0,14 pt contra iOS. Nuestro panel sale con 38 dp y a 33 ms ya mide 104 frente a 48. Además, iOS rebasa un 2,8 % (máximo a 265 ms) y nosotros un 1,1 %.
2. **Deriva al abrir: 60 → 36 dp,** con los mismos muelles (`spring(0.6f, 576f)` y `spring(0.9f, 400f)`, normalización 0,2865).
   - Con signo según el sentido de apertura: negativa si el menú abre hacia arriba, como el del equipo en la hoja.
   - Con menús de 2 filas, ~23 dp. **No usar 12.**
   - Por qué: medida de 36 pt (30–43) con la misma forma (error 0,7 pt). Con 60 la burbuja cae casi el doble.
3. **Cierre.**
   - `q.animateTo(1f, spring(dampingRatio = 0.8f, stiffness = 165f))` con el rectángulo interpolado del panel a un círculo de 18 dp en el centro del botón (18·W/H si H > W), en lugar de `0,2 + 0,8u` con `spring(0.86f, 324f)`.
   - Deriva igual que ahora: 49–50 dp, `spring(1f, 400f)`/`spring(1f, 576f)`, normalización 0,2047, en el sentido de apertura.
   - Por qué: con el suelo de 0,2 el panel acaba en 50 dp encima del botón y hay que fundirlo. En iOS la gota se mete en el botón: 44 pt a 226 ms y 18 pt a 324 ms.
   - Quitar el fundido del vidrio (`glassAlpha` = u/0,25). A deja de dibujarse cuando ya está dentro del botón (ancho ≤ botón, hacia los 230 ms) o al terminar (`visibilityThreshold` 0,5 dp).
4. **El botón como segunda gota (B) en vez de esconderlo.**
   - **Al abrir:** un círculo de vidrio del tamaño del botón que, con el mismo `p`, encoge a 11 dp y se desplaza a `botón + 0,25·(centro_panel − botón)`. Queda debajo del panel; dibujarlo debajo de A.
   - **Al cerrar:** vuelve con `q` (11 → 40 dp) y con el rebote `(S(0.70f, 289f) − S(1.0f, 324f))/0,1397 × 15 dp` **hacia el lado contrario a la deriva** (hacia arriba en la cabecera). En pantalla, el botón sube ~9 dp y baja hacia los 200–480 ms.
   - El icono (⋮) aparece cuando B pasa de ~30 dp.
   - Por qué: así sale en iOS la "gota con punta" al abrir y la "lágrima que se reabsorbe" al cerrar sin metabolas. Hoy el botón desaparece y reaparece de golpe.
   - En la cápsula ⋮ + Compartir, B es la cápsula entera (101 × 44 → punto).
5. **Contenido a tamaño final, no escalado.**
   - El `Column` lleva la escala inversa de la gota (`scaleX = m·W/w`, `scaleY = m·H/h`) y sigue a su centro. La capa del panel recorta con su forma (`clip = true` con la misma `shape` en el `layerBlock`).
   - Lente `m`: 1,0 a 100 ms → 1,10 a 180 ms → 1,0 a 300 ms, con smoothstep en las dos rampas.
   - Por qué: en iOS las filas no encogen con la gota; van a tamaño real o aumentadas y la burbuja las recorta. Hoy encogen al 15 %.
6. **Tiempos del contenido al abrir.**
   - Alfa: smoothstep de 40 a 140 ms. Hoy, de 120 a 220: llega tarde, y en iOS ya se ve borroso a 70 ms.
   - Desenfoque: 10 dp → 0 de 170 a 215 ms. Hoy, de 8 a 0 entre 130 y 230 ms. En iOS sigue borroso (≤ 4 % de nitidez) hasta ~175 ms y enfoca en ~40 ms, justo cuando el panel llega a su ancho.
   - Mejor ligar ambos a `p` para que una interrupción no los rompa: alfa = smoothstep(0,15 → 0,6) y desenfoque a 0 entre p = 0,93 (primer paso) y 1,0.
7. **Contenido al cerrar.** Alfa 1 → 0 en 0–100 ms (≈ 0,35 a 60 ms) y desenfoque 0 → 8 dp en 0–50 ms. Por qué: a 55–75 ms ya está al 25–40 % de contraste y borroso. Hoy depende de u, que con el muelle nuevo cae más despacio.
8. **Radio:** ligarlo a `p` en lugar del reloj: `ρ = ρ₀ + (1 − ρ₀)·(1 − smoothstep(0.55f, 1f, p))`, con r = ρ·mitad del lado. Al cerrar, `ρ = ρ₀ + (1 − ρ₀)·smoothstep(0f, 0.45f, q)`: hacia los 100 ms ya es redondo, como en el vídeo (ρ ≈ 0,7 a ~70 ms, como el §4). Por qué: iOS ya es "squircle" a p ≈ 0,8 y rectángulo al llegar a tamaño completo (~205 ms); el reloj de 140 + 145 ms termina 80 ms tarde. ρ₀: iOS ≈ 31 pt; nuestro `MenuCorner` = 22 dp. Subirlo sigue siendo decisión del usuario.
9. **Desenfoque del fondo del panel:** subirlo con el tamaño: ~3 dp con la gota de ~100 dp → ~5 dp a 220 dp → valor de reposo al llegar a tamaño completo. Cuantizar a 3–4 pasos (cada cambio de `blur()` rehace el efecto; ver §10.7). Por qué: en iOS el tablero se transparenta al 22 % en la gota pequeña. Además abarata los primeros fotogramas. El velo va completo desde el primer fotograma.
10. **Abrir al levantar el dedo** (`detectTapGestures`/`clickable`, como ahora). **No implementar** pulsar y arrastrar hasta una fila: el `Menu` de la barra de iOS 27 no lo hace. Elegir una fila cierra con el mismo cierre que tocar fuera.
11. **Submenú (si se añade):** desplegarlo dentro del mismo panel (el alto crece con ~`spring(0.85f, 93f)`, ~0,5 s), con una tarjeta de vidrio con cabecera y chevrón sobre la parte baja del padre y las filas del padre al 50 %. Plegar con `spring(1f, 248f)`.
12. **Modo rendimiento:** sin cambios respecto al §10.5.

### 12.9 Sin confirmar

- Todo es del **simulador** con toques sintéticos de XCUITest. El retraso entre el toque y la animación (160–420 ms) es del simulador. Que el menú abra al levantar el dedo y no al bajarlo conviene comprobarlo en el iPhone del usuario.
- **Radio frente al tiempo:** medido a ojo en 6–8 fotogramas (±0,1 en ρ). La sonda no lo da.
- **Opacidad, desenfoque y lente del contenido:** solo del vídeo, cuyos tiempos se desvían en los cierres. Valores aproximados.
- La lente fuerte de la fase de burbuja (texto × 1,5–1,6 y reflejado en el borde) solo se vio en aperturas con el hilo colgado, en momentos que no se pueden fechar.
- **Interrupciones** (tocar durante la apertura) y **menú contextual de fila** (vídeo 45): la prueba no registró nada.
- Por qué la deriva varía 30–43 pt entre repeticiones iguales: no se encontró relación con la duración del toque.
- Desenfoque del fondo en reposo: solo la cota σ ≥ 6 pt con el tablero de 6 pt (el §2 estimaba ~20 pt). Para medirlo haría falta un tablero más grueso (12–24 pt).
