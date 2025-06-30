# source "$(brew --prefix)/Caskroom/gcloud-cli/latest/google-cloud-sdk/path.zsh.inc"
# herdr の prefix (ctrl+s) がフロー制御で画面停止しないよう無効化
stty -ixon

# if command -v wt >/dev/null 2>&1; then eval "$(command wt config shell init zsh)"; fi

# Useful support for interacting with Terminal.app or other terminal programs
[ -r "/etc/zshrc_$TERM_PROGRAM" ] && . "/etc/zshrc_$TERM_PROGRAM"

# eval "$(mise activate zsh)"

export LANG=C.UTF-8
export LC_ALL=C.UTF-8

