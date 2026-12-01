# vhs plus what the demo needs: git and ssh-keygen to build the throwaway
# accounts in setup.sh.
FROM ghcr.io/charmbracelet/vhs:v0.12.1
RUN apt-get update \
  && apt-get install -y --no-install-recommends git openssh-client ca-certificates curl \
  && rm -rf /var/lib/apt/lists/*
