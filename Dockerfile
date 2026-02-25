FROM node:22-bookworm@sha256:cd7bcd2e7a1e6f72052feb023c7f6b722205d3fcab7bbcbd2d1bfdab10b1e935

# Install Bun (required for build scripts)
RUN curl -fsSL https://bun.sh/install | bash
ENV PATH="/home/node/.local/bin:/root/.bun/bin:${PATH}"

RUN corepack enable

WORKDIR /app
RUN chown node:node /app

ARG OPENCLAW_DOCKER_APT_PACKAGES=""
RUN if [ -n "$OPENCLAW_DOCKER_APT_PACKAGES" ]; then \
      apt-get update && \
      DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $OPENCLAW_DOCKER_APT_PACKAGES && \
      apt-get clean && \
      rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*; \
    fi

# Optional Claude Code CLI install for helper-assisted build lane.
ARG OPENCLAW_INSTALL_CLAUDE_CODE="1"
ARG CLAUDE_CODE_VERSION="2.1.51"
RUN if [ -n "$OPENCLAW_INSTALL_CLAUDE_CODE" ]; then \
      npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" && \
      claude --version; \
    fi

# Install gog CLI for Gmail/Calendar/Drive tools.
# Set OPENCLAW_INSTALL_GOG="" to skip.
ARG OPENCLAW_INSTALL_GOG="1"
ARG GOGCLI_VERSION="0.11.0"
RUN if [ -n "$OPENCLAW_INSTALL_GOG" ]; then \
      set -eux; \
      ARCH="$(dpkg --print-architecture)"; \
      case "$ARCH" in \
        amd64) GOG_ARCH="amd64" ;; \
        arm64) GOG_ARCH="arm64" ;; \
        *) echo "Unsupported arch for gogcli: $ARCH" && exit 1 ;; \
      esac; \
      URL="https://github.com/steipete/gogcli/releases/download/v${GOGCLI_VERSION}/gogcli_${GOGCLI_VERSION}_linux_${GOG_ARCH}.tar.gz"; \
      curl -fsSL "$URL" -o /tmp/gogcli.tgz; \
      tar -xzf /tmp/gogcli.tgz -C /tmp; \
      install -m 0755 /tmp/gog /usr/local/bin/gog; \
      rm -f /tmp/gogcli.tgz /tmp/gog; \
      gog --version; \
    fi

COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY --chown=node:node ui/package.json ./ui/package.json
COPY --chown=node:node patches ./patches
COPY --chown=node:node scripts ./scripts
RUN install -d -m 0755 -o node -g node /home/node/.local/bin
COPY --chown=node:node scripts/claude-build-helper.sh /home/node/.local/bin/claude-build-helper
RUN chmod 0755 /home/node/.local/bin/claude-build-helper

USER node
# Local worktrees can diverge from committed lockfiles; allow install to proceed
# for local gateway images.
RUN pnpm install --no-frozen-lockfile

# Optionally install Chromium and Xvfb for browser automation.
# Build with: docker build --build-arg OPENCLAW_INSTALL_BROWSER=1 ...
# Adds ~300MB but eliminates the 60-90s Playwright install on every container start.
# Must run after pnpm install so playwright-core is available in node_modules.
USER root
ARG OPENCLAW_INSTALL_BROWSER=""
RUN if [ -n "$OPENCLAW_INSTALL_BROWSER" ]; then \
      apt-get update && \
      DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends xvfb && \
      mkdir -p /home/node/.cache/ms-playwright && \
      PLAYWRIGHT_BROWSERS_PATH=/home/node/.cache/ms-playwright \
      node /app/node_modules/playwright-core/cli.js install --with-deps chromium && \
      chown -R node:node /home/node/.cache/ms-playwright && \
      apt-get clean && \
      rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*; \
    fi

USER node
COPY --chown=node:node . .
RUN pnpm build
# Force pnpm for UI build (Bun may fail on ARM/Synology architectures)
ENV OPENCLAW_PREFER_PNPM=1
RUN pnpm ui:build

ENV NODE_ENV=production

# Security hardening: Run as non-root user
# The node:22-bookworm image includes a 'node' user (uid 1000)
# This reduces the attack surface by preventing container escape via root privileges
USER node

# Start gateway server with default config.
# Binds to loopback (127.0.0.1) by default for security.
#
# For container platforms requiring external health checks:
#   1. Set OPENCLAW_GATEWAY_TOKEN or OPENCLAW_GATEWAY_PASSWORD env var
#   2. Override CMD: ["node","openclaw.mjs","gateway","--allow-unconfigured","--bind","lan"]
CMD ["node", "openclaw.mjs", "gateway", "--allow-unconfigured"]
