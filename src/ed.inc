;
; ed.inc - Declarations communes d'ED pour Commodore 64 (assembleur ca65)
;
; Reecriture en assembleur 6502 de la version C (cc65), elle-meme portee
; de la version 5.0.2 pour MS-DOS. Memes menus, memes boites, meme moteur.
;
; Memoire :
;   $0801-...   programme
;   ...-$CFFF   le texte, en tampon a trou (TXT_START, fin du programme,
;               arrondie a la page, a TXT_END)
;   $D000-$FFF9 les reserves (presse-papiers, annulation) : RAM cachee
;               sous les entrees-sorties et le KERNAL (voir buf.s)
;   $0400       l'ecran, $D800 ses couleurs
;
; Page zero : ED prend $02-$8F, la zone du BASIC (sauvee au demarrage et
; rendue en quittant). Le KERNAL garde $90-$FF.
;
; Conventions : une valeur de 16 bits passe dans A (octet bas) et X
; (octet haut) ; les autres parametres dans des variables de page zero
; nommees. Les routines ne promettent rien sur A, X et Y sauf mention.

        .setcpu "6502"

; ------------------------------------------------------------- version
.define ED_VERSION "5.1.0-c64"

; ------------------------------------------------------------- ecran
SCOLS   = 40
SROWS   = 25
VRAM    = $0400
CRAM    = $D800
VIC     = $D000

MROW    = 0                     ; barre de menus
TROW0   = 2                     ; premiere rangee de texte
TROWS   = 21                    ; rangees 2 a 22
TCOL0   = 1                     ; premiere colonne de texte
TCOLS   = 38                    ; colonnes 1 a 38
SROW    = SROWS - 1             ; barre d'etat
LAYW    = TCOLS - 1             ; largeur de coupure des rangees (37)

; Couleurs : un attribut = R eventuel (caractere en negatif) + une couleur
R       = $80
C_BLACK = 0
C_WHITE = 1
C_RED   = 2
C_CYAN  = 3
C_BLUE  = 6
C_YELLOW= 7
C_LRED  = 10
C_DGREY = 11
C_GREY  = 12
C_LGREY = 15

A_TEXT  = C_LGREY
A_SEL   = R | C_LGREY
A_FRAME = C_LGREY
A_TITLE = R | C_LGREY
A_STAT  = C_WHITE               ; sur fond cyan (sbar_bg, scr.s)
A_SBAR  = C_GREY
A_THUMB = R | C_BLACK
A_MENU  = R | C_LGREY
A_MHOT  = R | C_WHITE
A_MSEL  = C_WHITE
A_MSELH = C_YELLOW
A_MDIS  = R | C_GREY
A_MSDIS = C_GREY
A_DLG   = R | C_LGREY
A_DERR  = R | C_LRED
A_DSHAD = R | C_BLACK
A_DFSEL = C_LGREY
A_DLSEL = C_WHITE
A_DBDEF = R | C_WHITE
CUR_INS = C_WHITE
CUR_OVR = C_YELLOW

; Traits (PETSCII du jeu minuscules)
G_H     = $C0
G_V     = $DD
G_TL    = $B0
G_TR    = $AE
G_BL    = $AD
G_BR    = $BD
G_LT    = $AB
G_RT    = $B3
G_SH    = $A6

NL      = 13                    ; fin de paragraphe : RETURN
NAMELEN = 20                    ; nom complet "lecteur:nom" (fdl.s, fio.s)

; ------------------------------------------------------------- memoire
TXT_END = $D000                 ; fin du tampon de texte (exclue)
RES_BEG = $D000                 ; reserves
RES_END = $E000                 ; (exclue) : HICODE ensuite, sous le KERNAL

; Les reserves (buf.s), dans l'ordre ou elles se suivent en memoire
ST_CLIP = 0                     ; presse-papiers
ST_JRN  = 1                     ; journal d'annulation (pile)
ST_RED  = 2                     ; journal de refaire (pile)
ST_UDEL = 3                     ; modification courante : texte supprime
ST_UINS = 4                     ; ...texte insere

; ------------------------------------------------------------- touches
; Code de touche = octet rendu par GETIN (voir kbd.s pour les tables).
K_UP    = $91
K_DOWN  = $11
K_LEFT  = $9D
K_RIGHT = $1D
K_HOME  = $13
K_END   = $93                   ; CLR
K_PGUP  = $87                   ; F5
K_PGDN  = $88                   ; F7
K_DEL   = $94                   ; INST : efface a droite
K_BKSP  = $14                   ; DEL : efface a gauche
K_CLEFT = $06
K_CRIGHT= $FC
K_CHOME = $FB
K_CEND  = $04
K_CUP   = $07
K_CDOWN = $FD
K_CBKSP = $FE
K_CDEL  = $0A
K_F1    = $85
K_F3    = $86
K_F8    = $8C
K_TAB   = $5F                   ; <-
K_STAB  = $1B                   ; Maj+<-
K_ENTER = $0D
K_ESC   = $03                   ; RUN/STOP
K_ALTTAP= $FF                   ; C= seul (jamais rendu par GETIN)
.define CTRL(c) ($E0 | ((c) & $1F))

; ------------------------------------------------------------- commandes
.enum
        C_NONE
        C_LEFT
        C_RIGHT
        C_UP
        C_DOWN
        C_HOME
        C_END
        C_PGUP
        C_PGDN
        C_TOP
        C_BOTTOM
        C_WLEFT
        C_WRIGHT
        C_PARUP
        C_PARDOWN
        C_BKSP
        C_DEL
        C_WBKSP
        C_WDEL
        C_ENTER
        C_INS
        C_ESC
        C_SELALL
        C_COPY
        C_CUT
        C_PASTE
        C_FIND
        C_FINDNEXT
        C_SAVE
        C_OPEN
        C_NEW
        C_QUIT
        C_UNDO
        C_REDO
        C_ABOUT
        C_SAVEAS
        C_REPLACE
        C_KEYS
        C_CLEAR
        C_MENU
.endenum

; ------------------------------------------------------------- page zero
; Variables de travail, a usage local (chaque routine les reprend) :
ptr1    = $02
ptr2    = $04
ptr3    = $06
ptr4    = $08
tmp1    = $0A
tmp2    = $0B
tmp3    = $0C
tmp4    = $0D
tmp5    = $0E
tmp6    = $0F
w1      = $10                   ; mots de travail
w2      = $12
w3      = $14
w4      = $16

; Ecran (scr.s) : parametres des routines de dessin
s_row   = $18
s_col   = $19
s_n     = $1A
s_attr  = $1B
s_hot   = $1C
s_ptr   = $1D                   ; et $1E : adresse dans la memoire d'ecran
s_h     = $1F                   ; hauteur d'une boite
s_cp    = $43                   ; et $44 : adresse dans la memoire des couleurs

; Texte (buf.s)
g0      = $20                   ; debut du trou (adresse)
g1      = $22                   ; fin du trou (adresse du caractere suivant)
tlen    = $24                   ; longueur du texte
g0off   = $26                   ; g0 - TXT_START : position du trou

; Editeur (main.s)
cur     = $28                   ; position du curseur
anchor  = $2A                   ; autre bout de la selection, $FFFF : aucune
top     = $2C                   ; debut de la rangee du haut de la page

; Decoupage (lay.s)
l_src   = $2E                   ; caracteres de la rangee (fenetre)
l_scr   = $30                   ; ou dessiner la rangee
l_n     = $32                   ; caracteres disponibles dans la fenetre
l_split = $33                   ; indice du saut par-dessus le trou, $FF : aucun
l_eot   = $34                   ; la fenetre va jusqu'a la fin du texte
l_e     = $35                   ; caracteres consommes par la rangee
l_fill  = $36                   ; caracteres dessines
l_last  = $37                   ; apres le dernier espace, 0 : aucun
l_draw  = $38                   ; dessiner la rangee
l_start = $39                   ; et $3A : position du debut de la rangee
l_addr  = $3B                   ; et $3C : son adresse

; Reserves (buf.s)
h_src   = $3D                   ; et $3E
h_dst   = $3F                   ; et $40
h_cnt   = $41                   ; et $42

; Parametres des reserves (buf.s)
r_a     = $48                   ; et $49 : position dans le texte
r_n     = $4A                   ; et $4B : longueur

; Boites et menus (dlg.s, mnu.s)
d_ptr   = $4C                   ; et $4D : la boite en cours
c_ptr   = $4E                   ; et $4F : l'element en cours

; Clavier (kbd.s)
k_shift = $45                   ; la touche lue selectionne (C=+deplacement)
k_held  = $46                   ; C= enfonce
k_used  = $47                   ; ...et il a servi a autre chose

; ------------------------------------------------------------- macros
; 16 bits, octet bas d'abord. Pas de mystere : chacune est ecrite en
; clair ci-dessous, pour ne pas repeter dix fois les memes quatre lignes.

.macro  mov16   dst, src                ; dst = src (variable)
        lda     src
        sta     dst
        lda     src+1
        sta     dst+1
.endmacro

.macro  set16   dst, val                ; dst = val (constante)
        lda     #<(val)
        sta     dst
        lda     #>(val)
        sta     dst+1
.endmacro

.macro  ld16    src                     ; A/X = src
        lda     src
        ldx     src+1
.endmacro

.macro  st16    dst                     ; dst = A/X
        sta     dst
        stx     dst+1
.endmacro

.macro  cmp16   a1, a2                  ; C = 1 si a1 >= a2 (sans signe)
        lda     a1
        cmp     a2
        lda     a1+1
        sbc     a2+1
.endmacro

.macro  add16   dst, src                ; dst += src
        clc
        lda     dst
        adc     src
        sta     dst
        lda     dst+1
        adc     src+1
        sta     dst+1
.endmacro

.macro  sub16   dst, src                ; dst -= src
        sec
        lda     dst
        sbc     src
        sta     dst
        lda     dst+1
        sbc     src+1
        sta     dst+1
.endmacro

.macro  inc16   v
        inc     v
        bne     :+
        inc     v+1
:
.endmacro

.macro  dec16   v
        lda     v
        bne     :+
        dec     v+1
:       dec     v
.endmacro

; Appel d'une routine du KERNAL, masque d'ordinaire (voir kern, kbd.s ;
; le module doit importer kern)
.macro  kjsr    addr
        jsr     kern
        .word   addr
.endmacro
