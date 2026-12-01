#!/usr/bin/env bash
# Pinned toolchain versions. Data, not logic.
# Sourced, never executed. Kept bash 3.2 safe.
#
# Every version this tool installs is declared here and nowhere else, so
# "what will land on my machine" is one file to read rather than a grep
# across lib/modules. A module that hardcodes a version instead of
# reading it from here is a bug.
#
# Bump a pin here, run 'pnpm dry' to see the effect, then release. The
# values are exported because modules run in the same shell but are
# sourced by the registry after this file.

# === Node.js
#
# Fixed to one major so every machine set up by this tool lands on the
# same runtime. LTS deliberately, not the newest release: even-numbered
# majors only become LTS in the October after they ship, and a machine
# bootstrap is the wrong place to run a Current release. Bump when the
# next LTS line is cut and the team has moved.
IPILE_NODE_VERSION="24"

# The nvm installer is fetched by tag, never from a moving branch, so a
# rerun months later installs what was tested rather than whatever main
# happens to hold.
IPILE_NVM_VERSION="v0.40.8"

# === Neovim
#
# From the official release rather than the distro: Ubuntu's neovim is
# years behind what LazyVim needs. Pinned with GitHub's own SHA256 for
# each archive, checked before anything is unpacked.
IPILE_NVIM_VERSION="v0.12.6"
IPILE_NVIM_SHA256_LINUX_X86_64="474430d53e6264f6d6dd18db42d6dc9df3a1b56ca9e88a325bbf860e1a811d87"
IPILE_NVIM_SHA256_LINUX_ARM64="8f1f64a0bdb97247034038c3823c6cbad5bdf9ecd5751b85494b71c3ee04c815"
IPILE_NVIM_SHA256_MACOS_X86_64="481424f1dbc85f637d57e47d27d042aa9c883e5a4fe9ee64fc4ee9573b221998"
IPILE_NVIM_SHA256_MACOS_ARM64="1dbd148222b051ba6c307c4d17a318ed083df018a4f6a5a0ce46955ffc9ab87b"

# === Corepack shims
#
# Not hard pins. Corepack activates these once, and the packageManager
# field in each project pins the version that actually runs there, so
# holding a specific pnpm here would be overridden per repository
# anyway. Named regardless: a manifest that answers half the question
# sends people back to grepping the modules.
IPILE_PNPM_VERSION="latest"
IPILE_YARN_VERSION="stable"

# === Rust
#
# rustup's own channel name, not a version number. 'stable' tracks the
# six-week release train, which is what a Rust toolchain is expected to
# do; pinning an exact rustc would strand anyone whose project needs a
# newer one.
IPILE_RUST_TOOLCHAIN="stable"

export IPILE_NODE_VERSION IPILE_NVM_VERSION
export IPILE_PNPM_VERSION IPILE_YARN_VERSION
export IPILE_RUST_TOOLCHAIN
export IPILE_NVIM_VERSION IPILE_NVIM_SHA256_LINUX_X86_64 IPILE_NVIM_SHA256_LINUX_ARM64
export IPILE_NVIM_SHA256_MACOS_X86_64 IPILE_NVIM_SHA256_MACOS_ARM64
