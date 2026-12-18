### Changed

- Hopover's website is at `https://hopover.dev`, served by a Cloudflare Worker with static assets (`site/wrangler.jsonc`) instead of Cloudflare Pages, which Cloudflare now keeps for existing projects. The README's Get Hopover links to it. The deploy reads its token from 1Password's `Cloudflare deploy` item, which needs Workers Scripts edit permission, and Workers Routes edit on the `hopover.dev` zone.
- Building the website needs the site's address (`--site-url`, the `site` environment's `SITE_URL`): it no longer falls back to `hopover.pages.dev`, which is another product's site.
