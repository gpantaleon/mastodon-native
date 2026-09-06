# Mastodon Native

Cliente **nativo** de Mastodon para Ubuntu Touch, construido con Python + QML (Lomiri) y empaquetado con Clickable.

A diferencia de clientes basados en WebView, esta app consume directamente la **API REST de Mastodon** y renderiza todo con componentes nativos de Lomiri, por lo que no depende del frontend web de Mastodon (que dejó de funcionar en el navegador embebido de Ubuntu Touch).

## Características

- Inicio de sesión mediante OAuth
- Timeline de inicio con scroll infinito y pull-to-refresh
- Publicar toots y responder
- Favoritos y boosts
- Búsqueda de personas, hashtags y toots
- Ver perfiles y timelines de hashtags
- Imágenes con visor a pantalla completa (zoom)
- Reproducción de video y GIF
- Notificaciones (favoritos, boosts, menciones, seguidores)
- Enlaces, hashtags y menciones clicables
- Persistencia de sesión entre reinicios

## Tecnología

- **Python 3** (solo biblioteca estándar: `urllib`, `json`, `ssl` — sin dependencias externas)
- **PyOtherSide** como puente Python ↔ QML
- **QML / Lomiri** para la interfaz
- **Clickable** para build y empaquetado

## Compilar

Requiere [Clickable](https://clickable-ut.dev/).

```bash
# Probar en escritorio
clickable desktop

# Desplegar en dispositivo (conectado por ADB)
clickable

# Ver logs
clickable logs

# Construir el .click
clickable build
```

## Créditos

Basado en el proyecto original [ubtouch-mastodon](https://github.com/bendingthemrules/ubtouch-mastodon) de bendingthemrules, reescrito por completo de forma nativa con Python y PyOtherSide.

## Licencia

GNU GPL v3
