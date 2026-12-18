# ED — éditeur de texte pour Commodore 64

Portage d'[ED](https://github.com/olivier256/ED) 5.0.2 (MS-DOS, Turbo C 2.0)
sur Commodore 64, **en assembleur 6502** (ca65). Même moteur, mêmes menus, mêmes boîtes
de dialogue façon EDIT ; l'écran passe à 40 colonnes, le clavier est celui
du C64 et les fichiers sont des fichiers séquentiels (SEQ) en PETSCII sur
disquette. Aucune extension mémoire n'est nécessaire.

Cette branche (`asm`) est la réécriture en assembleur ; la première
version, en C avec cc65, reste sur la branche `main`.

| Menu Édition | Ouvrir | Remplacer |
|---|---|---|
| ![Menu Edition](docs/menu_edition.png) | ![Ouvrir](docs/ouvrir.png) | ![Remplacer](docs/remplacer.png) |

## Lancer ED

```
LOAD"ED",8
RUN
```

Le programme fait 109 blocs : sur une 1541 sans accélérateur, le
chargement prend un peu plus d'une minute. Avec l'Ultimate ou un
accélérateur, c'est quelques secondes. Ensuite, ED n'accède plus au
lecteur que pour ouvrir ou enregistrer un fichier.

La disquette `ed.d64` contient aussi `LISEZ-MOI`, un court texte d'essai.

## Fonctions

- **Retour automatique à la ligne** à l'affichage, après le dernier espace
  qui tient dans la rangée. Le fichier n'est jamais modifié par la coupure.
- **Menus façon EDIT** : C= (appuyé puis relâché seul) ou F8 active la
  barre ; C=+F, C=+E, C=+R ou C=+A ouvre directement un menu. Les commandes
  indisponibles sont grisées.
- **Barre d'état** en bas : les messages, ou « C= : Menus », et à
  droite la mémoire occupée par le texte, en pour cent. Le nom du fichier
  est sur le cadre, précédé d'un astérisque si le texte a été modifié.
- **Boîtes Ouvrir / Enregistrer sous** : liste des fichiers SEQ de la
  disquette, nom de la disquette, choix du lecteur (8 à 11), filtre avec
  `*` et `?`.
- **Chercher / Remplacer** avec « Majuscules/minuscules » et « Mot
  entier » ; remplacement après vérification de chaque occurrence ou d'un
  coup, annulable en une fois.
- **Annulation sur plusieurs niveaux** (CTRL+Z, CTRL+Y), dans la limite
  des 4 Ko de réserves. Les frappes successives forment une seule
  modification.
- **Enregistrement sûr** : ED écrit d'abord `ED-TMP`, le relit et le
  compare octet par octet au texte en mémoire ; l'ancien fichier n'est
  remplacé qu'ensuite.

## Clavier

F1 affiche la liste complète. Le C64 n'a ni Alt, ni Échap, ni Tab, ni Fin :

| PC (EDIT) | C64 (ED) |
|---|---|
| Alt, F10 | C= seul, F8 |
| Alt+F, E, R, A | C=+F, E, R, A |
| Échap | RUN/STOP |
| Tab, Maj+Tab (boîtes) | ←, Maj+← |
| Ctrl+lettre | CTRL+lettre |
| Maj+flèches (sélection) | C=+CRSR, C=+HOME, C=+F5/F7 (Maj inverse le sens des CRSR) |
| Origine, Fin | HOME, CLR (Maj+HOME) |
| Ctrl+Origine, Ctrl+Fin | CTRL+HOME, CTRL+CLR |
| Ctrl+flèches | CTRL+CRSR (avec Maj : dans l'autre sens) |
| Pg préc., Pg suiv. | F5, F7 |
| Retour arrière, Suppr | DEL, INST (Maj+DEL) |
| Ctrl+Retour arrière, Ctrl+Suppr | CTRL+DEL, CTRL+INST |
| Inser | CTRL+I |
| F3 | F3, CTRL+G |

| Fichier | | Édition | | Recherche | |
|---|---|---|---|---|---|
| Nouveau | CTRL+N | Annuler | CTRL+Z | Chercher | CTRL+F |
| Ouvrir | CTRL+O | Refaire | CTRL+Y | Suivant | CTRL+G, F3 |
| Enregistrer | CTRL+S | Couper | CTRL+X | Remplacer | CTRL+H |
| Enregistrer sous | Maj+CTRL+S | Copier | CTRL+C | | |
| Quitter | CTRL+Q | Coller | CTRL+V | | |
| | | Tout sélectionner | CTRL+A | | |

CTRL+P affiche la version et la mémoire utilisée. RESTORE ne fait rien
(RUN/STOP+RESTORE ne peut donc pas faire perdre le texte).

## Mémoire

ED n'utilise que les 64 Ko du C64 :

| Adresses | Contenu |
|---|---|
| `$0801`–`$54FF` | programme, constantes, variables |
| `$5500`–`$CFFF` | **le texte** (31 488 caractères), en tampon à trou |
| `$D000`–`$DFFF` | **réserves** : presse-papiers et annulation (4 Ko), sous les entrées-sorties |
| `$E000`–`$FFF9` | les commandes à boîtes (fichiers, recherche, aide : 7,6 Ko), sous le KERNAL |

ED tourne avec le BASIC et le KERNAL masqués. Il ne remet le KERNAL que
le temps d'un appel (lecteur, clavier), et ses interruptions le remettent
d'elles-mêmes pour lire le clavier (`kern` et `irq` dans `src/kbd.s`).
La barre d'état est en blanc sur cyan alors que le C64 n'a qu'une couleur
de fond : une interruption de balayage change cette couleur le temps de
la dernière rangée (`rast` dans `src/scr.s`).
Les commandes logées en `$E000` sont chargées à la suite du programme,
puis recopiées au démarrage ; le texte recouvre ensuite leur image. Les
détails sont dans `ed.cfg` et `src/ed.inc`.

## Limites

- Texte de 31 488 caractères au plus. Un fichier plus grand est chargé en partie,
  et ED refuse alors de l'enregistrer sous son nom.
- Presse-papiers et annulation : 4 Ko en tout. Au-delà, la copie est
  refusée et la modification ne peut plus être annulée (ED le signale).
- Pas d'accents : le jeu de caractères du C64 n'en a pas.
- Pas de sauvegarde automatique ni de `.BAK` : sur une 1541, ce serait
  trop lent.
- Vitesse, mesurée dans VICE (PAL) sur un texte de 29,5 Ko : une frappe,
  un effacement, un déplacement d'un caractère, d'un mot ou d'une rangée
  prennent moins d'une image (1/50 s). RETURN et le défilement d'une page
  vers le bas prennent un peu plus d'une à deux images ; une page vers le
  haut, jusqu'à 1/10 s ; le début ou la fin du texte, jusqu'à cinq images.
  Quand le clavier attend, ED rapproche le tampon à trou du curseur par
  petits morceaux : la première frappe après un grand saut ne paie pas le
  déplacement de 30 Ko d'un coup.

## Compilation

Il faut [cc65](https://cc65.github.io/) (seulement l'assembleur `ca65` et
l'éditeur de liens `ld65`) et, pour l'image de disquette et l'émulateur,
[VICE](https://vice-emu.sourceforge.io/) :

```
brew install cc65 vice
make            # ed.prg et ed.d64
make run        # lance ed.d64 dans x64sc
```

## Organisation des sources

| Fichier | Rôle |
|---|---|
| `src/main.s` | Démarrage et fin, boucle principale, commandes, annulation, déplacements |
| `src/ed.inc` | Constantes communes, page zéro, codes de touches et de commandes, macros 16 bits |
| `src/buf.s` | Texte en tampon à trou, réserves sous les E/S, journaux d'annulation |
| `src/lay.s` | Découpage en rangées, dessin, mise à jour partielle de l'écran |
| `src/scr.s` | Écriture directe en mémoire d'écran et de couleurs, cadres, curseur |
| `src/kbd.s` | Tables du clavier, raccourcis, C= seul ; appels au KERNAL et interruption |
| `src/mnu.s` | Barre de menus et menus déroulants |
| `src/dlg.s` | Boîtes de dialogue : messages, champs, cases, listes, boutons |
| `src/cmd.s` | Ouvrir, Enregistrer, Chercher, Remplacer, Clavier, A propos (sous le KERNAL) |
| `src/fdl.s` | Boîtes Ouvrir et Enregistrer sous (sous le KERNAL) |
| `src/fio.s` | Chargement, enregistrement vérifié, canal de commande (sous le KERNAL) |
| `ed.cfg` | Carte mémoire pour l'éditeur de liens |
| `exemple.seq` | Le texte d'essai, en PETSCII |

## Différences avec la version DOS

- 40 colonnes : boîtes resserrées, libellés raccourcis, une seule colonne
  dans les listes.
- Couleurs : le C64 n'a qu'une couleur de fond pour tout l'écran. Les
  barres et les boîtes grises sont faites de caractères en négatif.
- Pas d'image de travail de l'écran : ED dessine directement en mémoire
  vidéo, et ne redessine que les rangées qui ont changé.
- Pas de sauvegarde automatique (`NOM.SAV`) ni de `NOM.BAK`.
- Texte limité à 31 488 caractères au lieu de 8 Mo.
