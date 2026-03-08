# Storybook в CallsBot

## Что настроено

- Storybook `8.x` с фреймворком `@storybook/react-vite`
- Глобальная загрузка Tailwind 4 из `app/assets/stylesheets/application.tailwind.css`
- Mock-слой LiveKit в `.storybook/mocks/` для stories без реального соединения
- Docker-сервис `storybook` с пробросом порта `6006`

## Локальный запуск

```bash
npm run storybook
```

Доступ: `http://localhost:6006`

## Запуск через Docker

```bash
docker compose up storybook
```

Доступ: `http://localhost:6006`

## Сборка статического Storybook

```bash
npm run build-storybook
```

Результат: директория `storybook-static/`.

## Моки LiveKit

- `.storybook/mocks/livekit-components-react.jsx` — моки хуков и UI-обёрток (`useRoomContext`, `useTrackToggle`, `LiveKitRoom`, `GridLayout` и т.д.)
- `.storybook/mocks/livekit-client.js` — enum/константы (`RoomEvent`, `Track`, `DataPacket_Kind`)
- `.storybook/mocks/scenarios.js` — преднастроенные состояния (`connectedHost`, `connectedGuest`, `connecting`, `connectionError`, `disconnected`)

Для переключения сценариев используйте тулбар Storybook: `LiveKit scenario`.
