import { readFileSync } from 'node:fs';
import { cloudflare } from '@cloudflare/vite-plugin';
import { defineConfig } from 'vite';

export default defineConfig({
  publicDir: 'dist',
  plugins: [
    cloudflare(),
    {
      name: 'hopover-release',
      // Vite's HTML entry would otherwise overwrite the rendered page with its template.
      transformIndexHtml: {
        order: 'pre',
        handler: () => readFileSync('dist/index.html', 'utf8'),
      },
    },
  ],
});
