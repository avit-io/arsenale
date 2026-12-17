# Commands for working on the repository without Nix. With Nix: `nix flake check`.

EMACS   ?= emacs
# Sinopia: a clone beside this one, or SINOPIA=… its lisp/.
SINOPIA ?= ../sinopia/lisp
# Ocra (avit-io/ocra): a clone beside this one, or OCRA=… its lisp/.
OCRA    ?= ../ocra/lisp

.PHONY: test compile run libro site

# The laws, as tests of ERT.
test:
	$(EMACS) --batch -Q -L $(SINOPIA) -L lisp -l test/arsenale-test.el -f ert-run-tests-batch-and-exit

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

# The site, in _build/arsenale: the book, a page a chapter, with Org's own HTML export
# (tools/sito.el), in the colours of Ocra, which ocra writes.
site:
	mkdir -p _build/arsenale
	$(EMACS) --batch -Q -L $(OCRA) -l ocra -f ocra-batch css > _build/arsenale/ocra.css
	$(EMACS) --batch -Q -l tools/sito.el -f arsenale-sito-build
	@echo "Open _build/arsenale/index.html"
