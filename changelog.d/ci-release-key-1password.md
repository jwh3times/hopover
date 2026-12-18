### Changed

- The release workflow reads the release App's private key from 1Password's Hopover vault,
  through a service account, instead of keeping it as a GitHub secret.
  `node .github/release-app-key.mjs` stores a new key in the vault and checks the stored one
  signs in as the App.
