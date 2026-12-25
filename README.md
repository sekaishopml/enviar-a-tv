# Enviar a TV

App para iPhone que encuentra el video de una página web y lo envía a una TV por DLNA, sin las ventanas de anuncios.
Está pensada para una Samsung UN40J5500 (2015), pero sirve con cualquier TV que acepte video por DLNA.

## Instalar

1. En el iPhone, abre [la última versión](https://github.com/sekaishopml/enviar-a-tv/releases/latest) y descarga **EnviarATV.ipa**.
2. Ábrela con **SideStore**. La firma dura 7 días y SideStore la renueva.
3. La primera vez, permite el acceso a la **red local**: sin él no se puede encontrar la TV.

## Usar

1. Escribe la dirección de la página y dale play al video.
2. Aparece el panel con el video principal: el más largo y de mejor calidad.
3. Toca **Enviar a la TV**. Desde ahí se pausa, se adelanta y se cambia el volumen.

## Cómo envía el video

| Paso | Cuándo |
|---|---|
| Directo: la TV abre el enlace | La TV acepta ese enlace |
| A través del iPhone | La TV rechaza el enlace, como hacen las Samsung con `https` |

Cuando el video pasa por el iPhone, la app debe seguir abierta. Puede quedar en segundo plano.

## Lo que no hace

- No envía videos con DRM (Netflix, Disney+ y similares).
- No engaña a los servidores que solo entregan el video dentro de su propia página. En ese caso lo avisa.
- No convierte formatos: la TV tiene que poder reproducir el archivo.

## Código

| Carpeta | Contenido |
|---|---|
| `Nucleo/` | Lógica sin pantallas: listas M3U8, DLNA, revisión del video y retransmisor |
| `App/Navegador/` | Navegador, detector de videos y bloqueo de anuncios |
| `App/TV/` | Estado de la TV y de la reproducción |
| `App/Interfaz/` | Pantallas |
| `Pruebas/` | Pruebas con una TV y un servidor de mentira |

`swift test` ejecuta las pruebas sin iPhone. Cada cambio en `main` prueba, compila y publica una versión nueva con GitHub Actions.
