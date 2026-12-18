### Changed

- Hopover's website is served by a Cloudflare Worker with static assets (`site/wrangler.jsonc`) instead of Cloudflare Pages, which Cloudflare now keeps for existing projects. The deploy reads its token from 1Password's `Cloudflare deploy` item, which needs Workers Scripts edit permission.
- Building the website needs the site's address (`--site-url`, the `site` environment's `SITE_URL`): it no longer falls back to `hopover.pages.dev`, which is another product's site.
