# Security policy

Pantheon runs locally on your PC and reads usage data through two user-scoped, Windows DPAPI-encrypted tokens: an Olympus read-only token (`olympus-token.dpapi`, sent only to Olympus `/api/mcp`) and an optional Company Dashboard score token (`day-scores-token.dpapi`, sent only to Company Dashboard `/api/scores/today`), plus the seat registry read via GitHub CLI (`gh`) or `PANTHEON_REGISTRY_DIR`. If you find a way it could leak a token, read files it shouldn't, or run something unexpected, please report it privately.

## Reporting a vulnerability

- Use **[Report a vulnerability](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/security/advisories/new)** (GitHub private vulnerability reporting). Please don't open a public issue for security problems.
- Include the widget version (right-click the pill → *About*), your Windows version, and the steps to reproduce.
- Never include a real Olympus token, Company Dashboard score token, `olympus-token.dpapi`, `day-scores-token.dpapi`, or GitHub CLI credentials. Describe what was exposed and where instead.

We aim to reply within 7 days and to publish a fixed release as soon as one is ready.

## Supported versions

Only the [latest release](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest) gets security fixes.
