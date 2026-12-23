# Commands for working on the repository without Nix. With Nix: `nix flake check`.

EMACS   ?= emacs
# Sinopia: a clone beside this one, or SINOPIA=… its lisp/.
SINOPIA ?= ../sinopia/lisp
# Ocra (avit-io/ocra): a clone beside this one, or OCRA=… its lisp/.
OCRA    ?= ../ocra/lisp

.PHONY: test compile run libro site

# The laws, as tests of ERT.
test:
	$(EMACS) --batch -Q -L $(SINOPIA) -L lisp -l $(SINOPIA)/../tools/good-parts.el \
	  -l test/arsenale-test.el -f ert-run-tests-batch-and-exit

# No warning is let through.
compile:
	$(EMACS) --batch -Q -L $(SINOPIA) -L lisp --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile lisp/*.el
	rm -f lisp/*.elc

# make run ARGS='--structure esempio/bici.eld esempio/fatti.eld'
run:
	$(EMACS) --batch -Q -L $(SINOPIA) -L lisp -l sinopia-effect -f sinopia-script-run -- bin/arsenale.el $(ARGS)

# The book (libro/*.org): every example evaluated again, and what Emacs answers written under
# it. The test arsenale-libro-is-current checks it stays so.
libro:
	$(EMACS) --batch -Q -L $(SINOPIA) -L lisp -l tools/libro.el -f arsenale-libro-update

# The site, in _build/arsenale: the book, a page a chapter, as Ocra writes a folder of Org.
site:
	$(EMACS) --batch -Q -L $(OCRA) -l ocra-libro -f ocra-libro-batch libro _build/arsenale
	@echo "Open _build/arsenale/index.html"
