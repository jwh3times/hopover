### Fixed

- The Windows API tests now retry when they read `server.json` while Hopover is still writing it.
  This prevents an intermittent failure during server startup.
