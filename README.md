# Arsenale

Un MRP in cui aggiungere un fabbisogno è già il calcolo. È scritto in Emacs Lisp sopra
[Sinopia](https://github.com/avit-io/sinopia): valori, un'operazione sola, e le leggi come test.

L'Arsenale è il cantiere dove Venezia costruiva le galee in serie, con pezzi uguali tenuti a
magazzino.

Il libro, [Una galea al giorno](https://avit-io.github.io/arsenale/), lo racconta un capitolo
per volta, con esempi che si rieseguono (`libro/`, `make libro`).

```elisp
(arsenale-add distinta arsenale-empty
              (arsenale-fact-ledger (arsenale-fact-need 'bici 10 30)))
;; ⇒ (STATO VARIAZIONE), e la variazione è
;;    ((bici (30 . 10)) (cerchio (25 . 20)) (raggio (25 . 800)) (ruota (28 . 20)) (telaio (28 . 10)))
```

## L'idea

**I fatti sono un gruppo.** Un fabbisogno è una quantità di un articolo a una data. I fatti
sono le somme di `(ARTICOLO DATA QUANTITÀ)` con quantità intere, cioè ℤ[articolo × tempo], e la
lista vuota è lo zero. Un fabbisogno è positivo; ciò che c'è, a scorta o in arrivo, è negativo.
È il gruppo che i fabbisogni fanno quando a ognuno si dà l'opposto (la costruzione di
Grothendieck): per questo una cancellazione si aggiunge come ogni altro fatto, e ciò che cambia
in un piano è a sua volta un piano.

**L'operazione è una, ed è chiusa.** `arsenale-add` prende uno stato e dei fatti, e dà lo stato
dopo e la variazione degli ordini. Stato, fatti e variazione sono dello stesso tipo, un libro
`((ARTICOLO (DATA . QUANTITÀ) …) …)`. Non c'è un calcolo «rigenerativo» a parte: è tutti i fatti
aggiunti in una volta allo stato vuoto. Aggiungere `a` e poi `b` lascia lo stesso stato che
aggiungere `a + b`: è un'azione del gruppo sugli stati.

**Tre algebre, una per cosa.**

| che cosa               | algebra            | dove                                                    |
|------------------------|--------------------|---------------------------------------------------------|
| che cosa serve sotto   | lineare            | la distinta: ogni riga è `q · z^(−L)`, quantità e anticipo |
| che cosa si ordina     | una chiusura       | `arsenale-net`: i minimi ordini che coprono i fabbisogni |
| quando                 | (max, +)           | `arsenale-lead`: il cammino più lungo giù per la distinta |

La distinta è una matrice su ℤ[z⁻¹], nilpotente perché non ha cicli. Il netto non è lineare:
è il più piccolo cumulato non decrescente, a multipli del lotto, che sta sopra il cumulato dei
fabbisogni. È il solo punto in cui la variazione dipende dallo stato: un fabbisogno che la
scorta copre non ordina niente. La regola del delta, articolo per articolo dall'alto, è

```
δordini(i)      = netto(fabbisogni(i) + δfabbisogni(i)) − ordini(i)
δfabbisogni(c) += q · z^(−L(i)) · δordini(i)        per ogni parte c di i
```

e dove `δordini` è zero la propagazione si ferma. Senza scorte e senza lotti il netto è
l'identità: la variazione non dipende più dallo stato, e `arsenale-add` è un omomorfismo.

## Al più tardi, al più presto

**Al più tardi** è il piano stesso. Gli ordini sono i minimi che coprono, quindi ognuno arriva
quando serve e parte il suo lead time prima (`arsenale-releases`). `arsenale-start` dà la prima
partenza di una variazione: è quanto si può aspettare.

**Al più presto** si chiede di un fabbisogno: la prima data a cui aggiungerlo non ordina niente
che sarebbe già dovuto partire (`arsenale-earliest`). Un fabbisogno messo più tardi ordina di
meno e più tardi, a ogni articolo: quindi la prima data esiste, e si trova per bisezione. Con il
magazzino vuoto è oggi più il lead time cumulato; con le scorte è prima.

## Lo script

```sh
make run ARGS='--structure esempio/bici.eld esempio/fatti.eld'
```

Ogni riga del file è un fatto: `(need ARTICOLO QUANTITÀ DATA)`, `(have ARTICOLO QUANTITÀ DATA)`,
`(cancel FATTO)`. Si parte dalla lista vuota, e a ogni fatto esce una riga di Lisp:

```
(step (have ruota 30 0) (change nil))
(step (need bici 10 30) (earliest 12) (start 18) (change ((bici (30 . 10)) (telaio (28 . 10)))))
(step (need bici 10 40) (earliest 12) (start 28) (change ((bici (40 . 10)) (cerchio (35 . 10)) (raggio (35 . 400)) (ruota (38 . 10)) (telaio (38 . 10)))))
(step (need bici 5 8) (earliest 12) (start -4) (change ((bici (8 . 5)) (cerchio (35 . 10)) (raggio (35 . 400)) (ruota (38 . 10)) (telaio (6 . 5)))))
(step (cancel (need bici 10 30)) (change ((bici (30 . -10)) (cerchio (35 . -20)) (raggio (35 . -800)) (ruota (38 . -20)) (telaio (28 . -10)))))
(done ((bici (8 . 5) (40 . 10)) (telaio (6 . 5) (38 . 10))))
```

Le prime dieci bici prendono le ruote dalla scorta, e sotto la ruota non cambia niente. Le
cinque per il giorno 8 sono in ritardo: `earliest` è 12, e `start` è prima di oggi. In più
tolgono ruote alla scorta, e l'ordine di ruote per il giorno 38 cresce.

## Le parole di fabbrica

| in fabbrica                               | qui                                         |
|-------------------------------------------|---------------------------------------------|
| fabbisogno lordo                          | `needs`, nello stato                        |
| ordini pianificati, alla data di consegna | `arsenale-orders`                           |
| alla data di rilascio                     | `arsenale-releases`                         |
| net change, contro rigenerativo           | `arsenale-add`, un fatto o tutti            |
| lotto multiplo                            | il quarto campo di un articolo              |
| lead time cumulato                        | `arsenale-lead`                             |
| data promettibile                         | `arsenale-earliest`                         |

## Le leggi

Sono in `test/arsenale-test.el`, su casi generati (`sinopia-law`):

- i libri sono un gruppo abeliano, e la lista vuota è lo zero;
- il netto copre, è il minimo che copre, cresce con i fabbisogni, e due volte è una volta;
- aggiungere uno alla volta è aggiungere tutto insieme; aggiungere e togliere lascia lo stato;
- gli ordini dopo sono gli ordini prima più la variazione;
- gli ordini sono quelli del calcolo dall'alto, scritto a parte senza delta;
- senza scorte e senza lotti la variazione non dipende dallo stato;
- chi è in tempo a una data lo è il giorno dopo; `arsenale-earliest` è la prima, e dal niente
  è il lead time cumulato.

## Provarlo

```
make test       # le leggi, come test di ERT
make compile    # nessun avviso passa
make libro      # rivaluta gli esempi del libro
make site       # il libro come sito, in _build/arsenale (i colori sono di ../ocra)
make run ARGS='--structure esempio/bici.eld esempio/fatti.eld'
nix flake check # tutto, da zero
```

Senza Nix serve Sinopia accanto (`../sinopia`), o `SINOPIA=…` il suo `lisp/`.

## Averlo

Lo script, come programma:

```sh
nix run github:avit-io/arsenale#arsenale -- --structure bici.eld fatti.eld
```

In Emacs, il flake dà un overlay che aggiunge `arsenale` ai pacchetti di ogni Emacs, accanto a
`sinopia`:

```nix
inputs.arsenale.url = "github:avit-io/arsenale";
# nixpkgs.overlays = [ arsenale.overlays.default ];
emacs.pkgs.withPackages (epkgs: [ epkgs.arsenale ])
```

Poi `(require 'arsenale)`.

## Che cosa non fa

- **Capacità infinita.** Ogni articolo si fa in qualunque quantità. Con una capacità gli ordini
  di due articoli dipendono l'uno dall'altro, e non c'è più un solo piano «al più tardi».
- **Solo lotto multiplo.** Niente lotto minimo, scorta di sicurezza o scarti.
- **Il tempo è un intero**, un giorno o un periodo. Le date sono stringhe al bordo, da leggere
  con un codec.
- **Ordini già partiti in ritardo.** `arsenale-earliest` guarda ciò che il fabbisogno aggiunge,
  non i ritardi che c'erano già.
- **La distinta è un parametro**, non un fatto: cambiarla vuol dire ripartire dalla lista vuota.
