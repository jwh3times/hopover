### Fixed

- A scan, a Back up and a Restore no longer wait forever when Docker is open but not answering. Each
  question to Docker now gets 30 seconds. After that, a Back up carries on without Docker's volumes
  and reports a problem, with the reason in Hopover's window (the terminal on Linux). A Restore puts
  the volumes on the to-do list.
- When Docker is running but fails to list its volumes, Hopover no longer takes that as having none.
  A Back up could finish without them and report no problem, and a Restore could write over volumes
  already on the PC.
- With an older Docker client, a stopped Docker is now reported as stopped. A Back up could take it
  as having no volumes.
