import { defineConfig } from "cf/config";

export default defineConfig({
	worker: {
		name: "hopover",
		compatibilityDate: "2026-12-18",
		workersDev: false,
		previewUrls: false,
		assets: {
			htmlHandling: "auto-trailing-slash",
		},
		domains: [
			"hopover.dev",
			"www.hopover.dev",
		],
	},
});
