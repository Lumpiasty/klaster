{ pkgs, lib, config, inputs, ... }:

let
  # Python with hvac, librouteros and Ansible (all built against Python 3.13)
  pythonWithLibs = pkgs.python313.withPackages (python-pkgs: with python-pkgs; [
    hvac
    librouteros
    ansible
  ]);

  # Standalone Ansible tools rebuilt against Python 3.13 so nothing pulls in 3.14
  ansibleLint = pkgs.ansible-lint.override {
    python3Packages = pkgs.python313Packages;
    ansible = pkgs.python313Packages.ansible;
  };
  ansibleLanguageServer = pkgs.ansible-language-server.override {
    python3 = pkgs.python313;
  };
in
{
  # Overlays - apply krew2nix to get kubectl with krew support
  overlays = [
    inputs.krew2nix.overlay
  ];

  # Environment variables
  env = {
    GREET = "devenv";
    TALOSCONFIG = "${config.devenv.root}/talos/generated/talosconfig";
    EDITOR = "vim";
    RESTIC_REPOSITORY = "s3:https://s3.eu-central-003.backblazeb2.com/lumpiasty-backups";
    VAULT_ADDR = "https://openbao.lumpiasty.xyz:8200";
    PATH = "${config.devenv.root}/utils:${pkgs.coreutils}/bin";
    PYTHON_BIN = "${pythonWithLibs}/bin/python";
    KUBECONFIG = "${config.devenv.root}/talos/generated/kubeconfig";
  };

  # Packages
  packages = with pkgs; [
    pythonWithLibs
    ansibleLint
    ansibleLanguageServer
    vim gnumake
    talosctl cilium-cli
    kubectx k9s kubernetes-helm
    (kubectl.withKrewPlugins (plugins: with plugins; [
      mayastor
      openebs
      browse-pvc
    ]))
    fluxcd
    restic
    openbao
    pv-migrate
    mermaid-cli
    tea
    woodpecker-cli
  ];

  # Scripts
  scripts.hello.exec = ''
    echo hello from $GREET
  '';

  # Shell hooks
  enterShell = ''
    source ${pkgs.bash-completion}/share/bash-completion/bash_completion
    echo "Environment ready!"
  '';

  # Tests
  enterTest = ''
    echo "Running tests"
    git --version | grep --color=auto "${pkgs.git.version}"
  '';

  # Ansible tooling comes from pythonWithLibs (Python 3.13) instead of
  # `languages.ansible`, which would pull in pkgs.python3 (3.14) and shadow it.
  # TODO: automatically manage collections from ansible/requirements.yml
  # For now, we need to manually install them with `ansible-galaxy collection install -r ansible/requirements.yml`
  # This is not implemented in devenv
}
