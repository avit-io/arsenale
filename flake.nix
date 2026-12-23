{
  description = "Arsenale: an MRP where adding a requirement is the computation, in Emacs Lisp";

  inputs.sinopia.url = "github:avit-io/sinopia";
  inputs.nixpkgs.follows = "sinopia/nixpkgs";
  # Ocra, for the colours of the site: the one Sinopia has.
  inputs.ocra.follows = "sinopia/ocra";
  # Taccuino: the skills taken from others, written in .agents/skills and checked. It has no inputs.
  inputs.taccuino.url = "github:avit-io/taccuino";

  outputs = { self, nixpkgs, sinopia, ocra, taccuino }:
    let
      # ponytail: x86_64-linux only, like Sinopia; genAttrs over systems when needed.
      system = "x86_64-linux";

      # Arsenale as a package of every Emacs, beside Sinopia, which it needs.
      overlay = nixpkgs.lib.composeExtensions sinopia.overlays.default (final: prev: {
        emacsPackagesFor = emacs: (prev.emacsPackagesFor emacs).overrideScope (efinal: eprev: {
          arsenale = efinal.trivialBuild {
            pname = "arsenale";
            version = "0.1.0";
            src = ./lisp;
            packageRequires = [ efinal.sinopia ];
          };
        });
      });
      pkgs = import nixpkgs { inherit system; overlays = [ overlay ]; };

      # The Emacs that has Arsenale, for the pkgs of the caller.
      withArsenale = pkgs: (pkgs.extend overlay).emacs-nox.pkgs.withPackages (epkgs: [ epkgs.arsenale ]);

      # The script as a program: bin/arsenale adds the facts one at a time.
      arsenale = sinopia.lib.giornata pkgs {
        name = "arsenale";
        script = ./bin/arsenale.el;
        loadPath = [ ./lisp ];
      };

      # The site: the book (libro/), a page a chapter, as Ocra writes a folder of Org. Nothing is
      # evaluated: the answers are in the files.
      site = import "${ocra}/nix/libro.nix" pkgs { name = "arsenale"; src = ./libro; };

      # The skills for who works here, those of Sinopia: how code is written, and how it is changed.
      # nix run .#skills writes them in .agents/skills.
      skills = taccuino.lib.compose pkgs {
        root = ./.;
        from = { inherit (sinopia.lib.skills) good-parts law-first refactoring; };
      };
    in
    {
      # (require 'arsenale) in one's own Emacs: emacs.pkgs.withPackages (epkgs: [ epkgs.arsenale ]).
      overlays.default = overlay;

      lib.emacs = withArsenale;

      packages.${system} = {
        default = pkgs.emacs-nox.pkgs.arsenale;
        # nix run .#arsenale -- --structure FILE [FACTS]
        inherit arsenale;
        # nix build .#site → the book as a site (https://avit-io.github.io/arsenale/)
        inherit site;
        # nix run .#skills → the skills of others, as flake.lock has them, in .agents/skills
        skills = skills.program;
      };

      checks.${system} = {
        inherit site;
        # The skills in the repository are those of flake.lock.
        skills = skills.check;

        # No warning is let through, the laws as tests, and the book's examples evaluated again.
        lisp = pkgs.runCommand "arsenale-test-lisp"
          {
            src = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [ ./bin ./lisp ./test ./libro ./tools ];
            };
            nativeBuildInputs = [ (sinopia.lib.emacs pkgs) ];
          } ''
          export HOME=$TMPDIR
          cp -r $src/. . && chmod -R u+w .
          emacs --batch -Q -L lisp --eval '(setq byte-compile-error-on-warn t)' \
            -f batch-byte-compile lisp/*.el
          rm -f lisp/*.elc
          emacs --batch -Q -L lisp -l ${sinopia}/tools/good-parts.el \
            -l test/arsenale-test.el -f ert-run-tests-batch-and-exit
          touch $out
        '';

        # The script as a program says of the example what the README says.
        script = pkgs.runCommand "arsenale-test-script" { nativeBuildInputs = [ arsenale ]; } ''
          export HOME=$TMPDIR
          arsenale --structure ${./esempio/bici.eld} ${./esempio/fatti.eld} > said
          test "$(tail -n 1 said)" = '(done ((bici (8 . 5) (40 . 10)) (telaio (6 . 5) (38 . 10))))'
          touch $out
        '';
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [ (sinopia.lib.emacs pkgs) pkgs.gnumake ];
      };

      formatter.${system} = pkgs.nixpkgs-fmt;
    };
}
