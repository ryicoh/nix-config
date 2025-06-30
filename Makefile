default: run-all

ETC_DIR ?= /etc
# ファイアウォールをオンにするか(0でオフ)。Mac miniはオンにすると不安定になるため、既定でオフにする
export ENABLE_FIREWALL ?= $(shell scutil --get LocalHostName 2>/dev/null | grep -q mac-mini && echo 0 || echo 1)

# sshdを有効にするか(1でオン、0でオフ)。SSHで入る先はMac miniだけなので、それ以外の端末ではオフにする
export ENABLE_SSHD ?= $(shell scutil --get LocalHostName 2>/dev/null | grep -q mac-mini && echo 1 || echo 0)

.PHONY: brew-uninstall clean

clean:
	rm -f tmp/run-darwin.sha256 tmp/run-skills.sha256

brew-uninstall:
	@set -eu; \
	brewfile=$$(mktemp); \
	trap 'rm -f "$$brewfile"' EXIT; \
	nix eval --raw .#darwinConfigurations.default.config.homebrew.brewfile --impure --extra-experimental-features 'flakes nix-command' > "$$brewfile"; \
	brew bundle cleanup --file="$$brewfile" --formula --cask --force

run-all:
	$(MAKE) run-darwin
	$(MAKE) run-home
	$(MAKE) run-skills
	$(MAKE) claude-settings
	$(MAKE) claude-icloud
	$(MAKE) codex-settings

run-darwin:
	@set -eu; \
	darwin_derivation=$$(nix eval --raw .#darwinConfigurations.default.system.drvPath --impure --extra-experimental-features 'flakes nix-command'); \
	makefile_hash=$$(shasum -a 256 Makefile); \
	hash=$$(printf '%s\n' "$$darwin_derivation" "$$makefile_hash" "$(ETC_DIR)" | shasum -a 256); \
	if [ -f tmp/run-darwin.sha256 ] && [ "$$hash" = "$$(cat tmp/run-darwin.sha256)" ]; then \
		echo "Skipping run-darwin: darwin configuration is unchanged"; \
		exit 0; \
	fi; \
	sudo $(MAKE) apply-darwin ETC_DIR="$(ETC_DIR)" ENABLE_FIREWALL="$(ENABLE_FIREWALL)" ENABLE_SSHD="$(ENABLE_SSHD)"; \
	mkdir -p tmp; \
	printf '%s\n' "$$hash" > tmp/run-darwin.sha256

apply-darwin:
	@set -eu; \
	for name in zshrc zprofile bashrc; do \
		file="$(ETC_DIR)/$$name"; \
		if [ -L "$$file" ] || [ ! -e "$$file" ]; then continue; fi; \
		backup="$$file.before-nix-darwin"; \
		if [ -e "$$backup" ]; then \
			if ! cmp -s "$$backup" "$$file"; then \
				echo "Existing backup differs from $$file:"; \
				diff -u "$$backup" "$$file" || true; \
			fi; \
		fi; \
		n=1; \
		while [ -e "$$backup" ] || [ -L "$$backup" ]; do \
			backup="$$file.before-nix-darwin.$$n"; \
			n=$$((n + 1)); \
		done; \
		mv "$$file" "$$backup"; \
		echo "Moved $$file to $$backup"; \
	done
	sudo -u ryicoh /opt/homebrew/bin/brew trust --formula hashicorp/tap/terraform
	sudo -u ryicoh /opt/homebrew/bin/brew trust --formula lambdalisue/tap/cclens
	nix run nix-darwin --extra-experimental-features 'flakes nix-command' -- switch --flake .#default --impure

run-home:
	nix run nixpkgs#home-manager -- switch --flake .#default

.PHONY: trust-cli
trust-cli:
	nix run .#trust-cli

fmt:
	nix fmt --extra-experimental-features 'flakes nix-command'

CLAUDE_SETTINGS ?= $(HOME)/.claude/settings.json

.PHONY: claude-settings
claude-settings:
	-@test -e "$(CLAUDE_SETTINGS)" || exit 0; \
		cp "$(CLAUDE_SETTINGS)" "$(CLAUDE_SETTINGS).bak" && \
		jq -s '.[2].hooks as $$add | reduce ($$add | to_entries[]) as $$e (.[0] * .[1]; reduce $$e.value[] as $$h (.; if any((.hooks[$$e.key] // [])[]; . == $$h) then . else .hooks[$$e.key] += [$$h] end))' \
			"$(CLAUDE_SETTINGS).bak" claude_setting.json claude_hooks.json > "$(CLAUDE_SETTINGS)"

CLAUDE_PROJECTS ?= $(HOME)/.claude/projects
CLAUDE_PROJECTS_ICLOUD ?= $(HOME)/Library/Mobile Documents/com~apple~CloudDocs/mac-app-settings/dot-claude/projects

# Claude Code のセッションとメモリーを iCloud Drive に置き、端末間で共有する(projects が既にあれば何もしない)
.PHONY: claude-icloud
claude-icloud:
	@mkdir -p "$(CLAUDE_PROJECTS_ICLOUD)" "$(dir $(CLAUDE_PROJECTS))"
	@test -e "$(CLAUDE_PROJECTS)" || ln -s "$(CLAUDE_PROJECTS_ICLOUD)" "$(CLAUDE_PROJECTS)"

CODEX_CONFIG ?= $(HOME)/.codex/config.toml

# codex_config.toml を ~/.codex/config.toml に上書きマージする(projects など Codex が書き込んだ設定は残す)
.PHONY: codex-settings
codex-settings:
	@set -eu; \
	mkdir -p "$$(dirname "$(CODEX_CONFIG)")"; \
	if [ ! -e "$(CODEX_CONFIG)" ]; then \
		cp codex_config.toml "$(CODEX_CONFIG)"; \
		exit 0; \
	fi; \
	cp "$(CODEX_CONFIG)" "$(CODEX_CONFIG).bak"; \
	nix run nixpkgs#yq-go --extra-experimental-features 'flakes nix-command' -- \
		ea -p toml -o toml '. as $$item ireduce ({}; . * $$item)' \
		"$(CODEX_CONFIG).bak" codex_config.toml > "$(CODEX_CONFIG).tmp"; \
	mv "$(CODEX_CONFIG).tmp" "$(CODEX_CONFIG)"

SSH_KEY ?= $(HOME)/.ssh/ryicoh_mac_rsa

# この Mac のログイン用の鍵を作り、公開鍵を表示する(既にあれば表示だけする)
.PHONY: ssh-new
ssh-new:
	@test -e "$(SSH_KEY)" || ssh-keygen -t rsa -b 4096 -f "$(SSH_KEY)"
	@echo "公開鍵(make ssh-key-add NAME=<端末> で登録する):"
	@cat "$(SSH_KEY).pub"

# 各 Mac へのログインを許可する公開鍵を登録する(既にあれば置き換える)。例: make ssh-key-add NAME=s26
.PHONY: ssh-key-add
ssh-key-add: export SSH_KEY_NAME = $(value NAME)
ssh-key-add:
	@./ssh-key-add.sh

# Keep global coding-agent skills in a separate declarative file.
include agent-skills.mk
