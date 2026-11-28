{
  config,
  lib,
  pkgs,
  username,
  repoUrl,
  ...
}:
let
  git = "${pkgs.git}/bin/git";
in
{
  home.username = username;
  home.homeDirectory = if pkgs.stdenv.isDarwin then "/Users/${username}" else "/home/${username}";
  home.stateVersion = "26.05";

  # Config files are real files at their standard XDG paths, checked out by the
  # bare repository in ~/.dotfiles. home-manager deliberately does not manage
  # them: it would replace them with store symlinks and editing would stop
  # working. What it does provide is the environment those files assume, plus
  # the one-time bootstrap below.

  xdg.enable = true;

  # ユーザー向けの CLI。system の environment.systemPackages ではなく home に
  # 置くのは、ログインユーザーだけが使うもので root には要らないため。
  # nix/shared/packages.nix (system 側) は設定ファイルが前提とする土台を揃える
  # 役割なので、そことも分けておく。
  #
  #   claude-code  ターミナルで動くコーディングエージェント (コマンド名は claude)
  home.packages = [
    pkgs.claude-code
  ];

  # skkeleton (nvim) 用の SKK 基礎辞書。上の方針 (設定ファイルは実体で置く)
  # の例外として store へのリンクにする。読むだけのデータで編集対象ではなく、
  # 4MB の実体をリポジトリに抱えたくもないため。
  #
  # AquaSKK には辞書を渡さない。AquaSKK は基礎辞書を自分で持って更新もする
  # ため、ここでリンクを張ると activation のたびに取り合いになる (AquaSKK が
  # 実体で置き直す -> home-manager が退避しようとして衝突する)。AquaSKK の
  # 学習辞書 (~/Library/Application Support/AquaSKK/skk-jisyo.utf8) も同様に
  # 書き込み対象なので触らない。
  #
  # skkeleton のユーザー辞書 (~/.skk/skkeleton-jisyo) も書き込みが要るので
  # 管理しない。初回に自分で作る。
  home.file.".skk/SKK-JISYO.L".source = "${pkgs.skkDictionaries.l}/share/skk/SKK-JISYO.L";

  # STARSHIP_CONFIG is set system-wide in nix/shared/common.nix instead of here:
  # home.sessionVariables lands in hm-session-vars.sh, which the repo's .zshrc
  # does not source (it has to stay portable to macOS and Windows).

  # Fetching and checking out are separate steps on purpose. Once the bare
  # repository exists nothing here touches the network again, so a rebuild works
  # offline; only the very first one needs to reach GitHub. Neither step is an
  # error hard enough to fail the activation - a machine with a working system
  # closure but no dotfiles is still usable, and the next switch retries.
  home.activation.bootstrapDotfiles = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
    gitDir="$HOME/.dotfiles"

    if [ ! -d "$gitDir" ]; then
      if run ${git} clone --bare --quiet ${repoUrl} "$gitDir"; then
        # Without this, git status lists every file under $HOME as untracked,
        # because the work tree is $HOME itself.
        run ${git} --git-dir="$gitDir" --work-tree="$HOME" \
          config status.showUntrackedFiles no
      else
        warnEcho "dotfiles を取得できなかった。次回の switch で再試行する"
      fi
    fi

    # .zshenv is the repository's marker file at the top of $HOME: present means
    # the checkout already happened.
    if [ -d "$gitDir" ] && [ ! -e "$HOME/.zshenv" ]; then
      run ${git} --git-dir="$gitDir" --work-tree="$HOME" checkout \
        || warnEcho "dotfiles の展開が既存ファイルと衝突した。退避してから checkout する"
    fi
  '';

  # tmux.conf ends with `run "$XDG_CONFIG_HOME/tmux/plugins/tpm/tpm"`, and
  # .config/tmux/.gitignore excludes plugins/, so tpm is never checked out.
  # Without this, every tmux start errors out until it is cloned by hand.
  home.activation.bootstrapTpm = lib.hm.dag.entryAfter [ "bootstrapDotfiles" ] ''
    tpmDir="${config.xdg.configHome}/tmux/plugins/tpm"
    if [ ! -d "$tpmDir" ]; then
      run ${git} clone --depth 1 --quiet https://github.com/tmux-plugins/tpm "$tpmDir" \
        || warnEcho "tpm を取得できなかった。次回の switch で再試行する"
    fi

    # tmux.conf が @plugin で宣言したプラグイン (テーマ等) を入れる。tpm 本体
    # だけでは見た目が反映されず、手で prefix + I を押す必要があったのを省く。
    # install_plugins は入っているものを skip する冪等なスクリプトなので毎回
    # 走らせてよい。tmux と git を名前で呼び、設定を $XDG_CONFIG_HOME から読む
    # ので、どちらも渡す (tmux の起動自体は要らないスクリプト)。
    if [ -x "$tpmDir/bin/install_plugins" ]; then
      run env PATH="${pkgs.tmux}/bin:${pkgs.git}/bin:$PATH" \
        XDG_CONFIG_HOME="${config.xdg.configHome}" \
        "$tpmDir/bin/install_plugins" \
        || warnEcho "tmux プラグインを取得できなかった。次回の switch で再試行する"
    fi
  '';

  # bare repository の work-tree が $HOME なので、コミットには author の設定が
  # 要る。生成先の ~/.config/git/ は .config/.gitignore で除外してあるため、
  # リポジトリの内容としては追跡されない。
  programs.git = {
    enable = true;

    # userName / userEmail / extraConfig は home-manager 26.05 で settings に
    # 統合された。git の設定名がそのままキーになる
    settings = {
      user.name = "i999rri";

      # このリポジトリは public。実アドレスを平文で置くとファイル内容として
      # 拾われるため、公開前提の noreply を使う。GitHub 上では同じアカウントに
      # 紐づく
      user.email = "68542115+i999rri@users.noreply.github.com";

      init.defaultBranch = "main";

      # 意図しないマージコミットを作らない
      pull.ff = "only";

      # 新しいブランチを push するのに -u を打たなくてよくする
      push.autoSetupRemote = true;

      # gh auth login で SSH を選んでいるため、HTTPS の URL でも SSH に寄せる
      url."git@github.com:".insteadOf = "https://github.com/";
    };
  };

  # cli.nix で入れている delta を diff の表示に使う。programs.git.delta から
  # 独立したオプションになり、git への配線も明示するようになった
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
  };

  programs.home-manager.enable = true;
}
