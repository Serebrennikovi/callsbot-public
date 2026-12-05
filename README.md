# CallsBot

## Storybook

- Local: `npm run storybook` (`http://localhost:6006`)
- Docker: `docker compose up storybook`
- Static build: `npm run build-storybook`

Detailed guide: `docs/4. guides/storybook_guide.md`.

## Local Rails keys and environment files

Rails reads `RAILS_MASTER_KEY` from the process environment or the local
`config/master.key` file. Keep decryption keys outside Git; environment-specific
`config/credentials/*.key` files and private environment archives are ignored too.
Encrypted `config/credentials.yml.enc` remains versioned. Supply the matching
key through your existing secret delivery mechanism when encrypted credentials
are needed; an ignored `.env` file is not automatically loaded by Rails itself.
Do not commit private `.env` files or their ZIP copies.
