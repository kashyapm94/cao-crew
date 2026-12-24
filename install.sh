#!/usr/bin/env bash
# Install cao-crew to ~/.local/bin. Run it from a clone of the repo.
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

src_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
bin_dir=$HOME/.local/bin

mkdir -p -- "$bin_dir"
install -m 755 "$src_dir/cao-crew" "$bin_dir/cao-crew"
printf 'Installed %s\n' "$bin_dir/cao-crew"

case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *)
    # shellcheck disable=SC2016 # $HOME and $PATH are for the user's shell
    printf 'Note: %s is not on your PATH. Add this to your shell profile:\n  %s\n' \
      "$bin_dir" 'export PATH="$HOME/.local/bin:$PATH"'
    ;;
esac
