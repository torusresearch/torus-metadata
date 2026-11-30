# Changesets

This service publishes nothing. The changeset entries are the production changelog. Nobody runs `changeset version`.

Add a changeset when a pull request changes what ships: `npm run changeset`. That includes source, the Dockerfile, build config, and dependencies.

The `changeset` check requires an entry unless every changed file is on the allowlist (`NO_CHANGESET_PATHS` in the `changeset` job of `.github/workflows/ci.yml`). Docs, CI, and tests need no entry. Dependabot pull requests and pull requests with the `skip-changeset` label need none.
