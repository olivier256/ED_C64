;
; kbd.s - Clavier du C64 et table des raccourcis
;
; Le KERNAL lit le clavier sous interruption et range les codes dans son
; tampon de 10 touches, que GETIN vide. Avec ses propres tables, CTRL+S
; donnerait le meme code que HOME, CTRL+Q que CRSR bas, et C=+lettre un
; caractere graphique. ED remplace donc les tables de Maj, de CTRL, de C=
; et de leurs combinaisons par les siennes (ci-dessous), et kbd_hook les
; choisit a chaque frappe. Chaque combinaison utile a ainsi un code :
;
;   CTRL+lettre        $E1-$FA (CTRL('A') a CTRL('Z'))
;   C=+lettre          $A1-$BA (ouvre un menu, comme Alt+lettre)
;   CTRL+HOME, CRSR, DEL, et avec Maj : debut/fin du texte, mots,
;                      paragraphes (voir ed.inc)
;   C=+CRSR, HOME, F5, F7 (et Maj) : deplacement en selectionnant, comme
;                      Maj+fleche sur PC (Maj sert deja a choisir le sens
;                      des deux touches CRSR)
;   <-                 Tab dans les boites ; Maj+<- : Maj+Tab
;
; C= appuye puis relache seul active la barre de menus, comme Alt dans
; EDIT. On surveille pour cela l'etat des touches de controle ($028D)
; pendant l'attente.

        .include "ed.inc"

        .export kbd_init
        .export kern, kbd_done, kbd_pending, kbd_get, kbd_wait
        .export kbd_alttap, kbd_altdown, key_cmd, printable, kbd_flush
        .export toupper
        .import scr_blink

SHFLAG  = $028D
NDX     = $C6
KEYLOG  = $028F
NMINV   = $0318
RPTFLG  = $028A
GETIN   = $FFE4
KT_NORM = $EB81                         ; table du KERNAL : touche seule

; Codes de deplacement avec C= : rendus comme la touche simple, avec
; k_shift a 1 (selection)
S_RIGHT = $0C
S_DOWN  = $0F
S_HOME  = $10
S_PGUP  = $15
S_PGDN  = $16
S_LEFT  = $17
S_UP    = $18
S_END   = $19
X_SAVEAS= $01                           ; CTRL+Maj+S
X_REDO  = $02                           ; CTRL+Maj+Z

        .data

; Les tables de decodage. Chacune donne le code de chacune des 64 touches
; (plus une case "pas de touche"), dans l'ordre de la matrice du clavier,
; le meme que les tables du KERNAL :
;
;   DEL    RETURN CRSR-> F7     F1     F3     F5     CRSR v
;   3      W      A      4      Z      S      E      Maj g.
;   5      R      D      6      C      F      T      X
;   7      Y      G      8      B      H      U      V
;   9      I      J      0      M      K      O      N
;   +      P      L      -      .      :      @      ,
;   livre  *      ;      HOME   Maj d. =      ^      /
;   1      <-     CTRL   2      espace C=     Q      STOP
;
; $FF : la combinaison ne donne rien. La table de Maj est celle du
; KERNAL, a quelques touches pres.
t_shft:  ; Maj
        .byte   $94, $0D, $9D, $8C, $89, $8A, $8B, $91
        .byte   $23, $D7, $C1, $24, $DA, $D3, $C5, $01
        .byte   $25, $D2, $C4, $26, $C3, $C6, $D4, $D8
        .byte   $27, $D9, $C7, $28, $C2, $C8, $D5, $D6
        .byte   $29, $C9, $CA, $30, $CD, $CB, $CF, $CE
        .byte   $DB, $D0, $CC, $DD, $3E, $5B, $FF, $3C
        .byte   $FF, $C0, $5D, $93, $01, $3D, $DE, $3F
        .byte   $21, $1B, $04, $22, $20, $02, $D1, $03
        .byte   $FF
t_cbm:  ; C=
        .byte   $FF, $0D, $0C, $16, $FF, $FF, $15, $0F
        .byte   $FF, $B7, $A1, $FF, $BA, $B3, $A5, $FF
        .byte   $FF, $B2, $A4, $FF, $A3, $A6, $B4, $B8
        .byte   $FF, $B9, $A7, $FF, $A2, $A8, $B5, $B6
        .byte   $FF, $A9, $AA, $FF, $AD, $AB, $AF, $AE
        .byte   $FF, $B0, $AC, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $10, $FF, $FF, $FF, $FF
        .byte   $FF, $1B, $FF, $FF, $FF, $FF, $B1, $03
        .byte   $FF
t_cbmsh:  ; C= et Maj
        .byte   $FF, $0D, $17, $FF, $FF, $FF, $FF, $18
        .byte   $FF, $B7, $A1, $FF, $BA, $B3, $A5, $FF
        .byte   $FF, $B2, $A4, $FF, $A3, $A6, $B4, $B8
        .byte   $FF, $B9, $A7, $FF, $A2, $A8, $B5, $B6
        .byte   $FF, $A9, $AA, $FF, $AD, $AB, $AF, $AE
        .byte   $FF, $B0, $AC, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $19, $FF, $FF, $FF, $FF
        .byte   $FF, $1B, $FF, $FF, $FF, $FF, $B1, $03
        .byte   $FF
t_ctrl:  ; CTRL
        .byte   $FE, $0D, $FC, $FF, $FF, $FF, $FF, $FD
        .byte   $FF, $F7, $E1, $FF, $FA, $F3, $E5, $FF
        .byte   $FF, $F2, $E4, $FF, $E3, $E6, $F4, $F8
        .byte   $FF, $F9, $E7, $FF, $E2, $E8, $F5, $F6
        .byte   $FF, $E9, $EA, $FF, $ED, $EB, $EF, $EE
        .byte   $FF, $F0, $EC, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $FB, $FF, $FF, $FF, $FF
        .byte   $FF, $1B, $FF, $FF, $FF, $FF, $F1, $03
        .byte   $FF
t_ctrlsh:  ; CTRL et Maj
        .byte   $0A, $0D, $06, $FF, $FF, $FF, $FF, $07
        .byte   $FF, $FF, $FF, $FF, $02, $01, $FF, $FF
        .byte   $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF
        .byte   $FF, $FF, $FF, $04, $FF, $FF, $FF, $FF
        .byte   $FF, $1B, $FF, $FF, $FF, $FF, $FF, $03
        .byte   $FF

; Table choisie selon $028D (Maj = 1, C= = 2, CTRL = 4) ; CTRL l'emporte
tabs:   .word   KT_NORM, t_shft, t_cbm, t_cbmsh
        .word   t_ctrl, t_ctrlsh, t_ctrl, t_ctrlsh

        .code

; ------------------------------------------------------------ kbd_hook
; Appelee par SCNKEY (vecteur KEYLOG) pour choisir la table qui traduit
; la touche en code ; la suite du decodage est celle du KERNAL.
kbd_hook:
        lda     SHFLAG
        and     #7
        asl     a
        tax
        lda     tabs,x
        sta     $F5
        lda     tabs+1,x
        sta     $F6
        jmp     $EAE0

; RESTORE (NMI) ne fait plus rien, au lieu de ramener le BASIC
nmi_rti:
        rti

; ------------------------------------------------------------ KERNAL
; ED tourne avec le KERNAL masque ($01 = $35 : E/S visibles, tout le reste
; en RAM), pour loger les commandes a boites en $E000. Deux portes le
; font reapparaitre le temps de s'en servir :
;
; kern : appel d'une routine du KERNAL (macro kjsr, ed.inc). L'adresse
; suit le JSR ; A, X, Y vont a la routine, A, X, Y et P en reviennent.
kern:   sta     k_a
        stx     k_x
        sty     k_y
        pla                             ; adresse du dernier octet du JSR
        sta     @l1+1
        sta     @l2+1
        clc
        adc     #2
        tax
        pla
        sta     @l1+2
        sta     @l2+2
        adc     #0
        pha                             ; retour apres l'adresse
        txa
        pha
        ldx     #1
@l1:    lda     $FFFF,x
        sta     @j+1
        inx
@l2:    lda     $FFFF,x
        sta     @j+2
        lda     #$36
        sta     $01
        lda     k_a
        ldx     k_x
        ldy     k_y
@j:     jsr     $FFFF
        php
        pha
        lda     #$35
        sta     $01
        pla
        plp
        rts

; irq : interruption arrivee KERNAL masque (vecteur $FFFE en RAM). On le
; fait reapparaitre et on entre dans son traitement ($FF48) avec une
; fausse pile d'interruption qui revient ici, ou l'on remet $01.
irq:    pha
        lda     $01
        pha
        lda     #$36
        sta     $01
        lda     #>irq_ret
        pha
        lda     #<irq_ret
        pha
        lda     #$24                    ; P : I mis, B a zero
        pha
        jmp     $FF48
irq_ret:pla
        sta     $01
        pla
        rti

        .bss
k_a:    .res    1
k_x:    .res    1
k_y:    .res    1
        .code

kbd_init:
        sei
        lda     #<kbd_hook
        sta     KEYLOG
        lda     #>kbd_hook
        sta     KEYLOG+1
        lda     #<nmi_rti
        sta     NMINV
        sta     $FFFA                   ; vecteur NMI en RAM (buf.s)
        lda     #>nmi_rti
        sta     NMINV+1
        sta     $FFFB
        lda     #<irq
        sta     $FFFE
        lda     #>irq
        sta     $FFFF
        cli
        lda     #$80
        sta     RPTFLG                  ; toutes les touches se repetent
kbd_flush:
        lda     #0
        sta     NDX
        rts

kbd_done:
        sei
        lda     #$48
        sta     KEYLOG
        lda     #$EB
        sta     KEYLOG+1
        lda     #$47
        sta     NMINV
        lda     #$FE
        sta     NMINV+1
        cli
        lda     #0
        sta     RPTFLG
        sta     NDX
        rts

; A : nombre de touches en attente (Z si aucune)
kbd_pending:
        lda     NDX
        rts

; A : C= enfonce (non nul) ou non
kbd_altdown:
        lda     SHFLAG
        and     #2
        rts

; C = 1 quand C= vient d'etre relache sans avoir servi a autre chose
kbd_alttap:
        lda     SHFLAG
        and     #2
        beq     @up
        lda     k_held
        bne     :+
        lda     #1
        sta     k_held
        lda     #0
        sta     k_used
:       lda     SHFLAG
        and     #5
        ora     NDX
        beq     @no
        lda     #1
        sta     k_used
@no:    clc
        rts
@up:    lda     k_held
        beq     @no
        lda     #0
        sta     k_held
        lda     k_used
        ora     NDX
        bne     @no
        sec
        rts

; Attend une touche (A = 0 : kbd_get la lira) ou C= seul (A = K_ALTTAP)
kbd_wait:
        lda     NDX
        bne     @key
        jsr     kbd_alttap
        bcs     @tap
        jsr     scr_blink
        jmp     kbd_wait
@key:   lda     #0
        rts
@tap:   lda     #K_ALTTAP
        rts

; Lit une touche (en l'attendant) : A = code, k_shift = selection
kbd_get:
        lda     NDX
        bne     :+
        jsr     scr_blink
        jmp     kbd_get
:       lda     k_held
        beq     :+
        lda     #1
        sta     k_used
:       kjsr    GETIN
        ldx     #1
        stx     k_shift
        ldx     #sel_n - 1
@sel:   cmp     sel_from,x
        beq     @found
        dex
        bpl     @sel
        ldx     #0
        stx     k_shift
        rts
@found: lda     sel_to,x
        rts

sel_from:
        .byte   S_RIGHT, S_LEFT, S_DOWN, S_UP, S_HOME, S_END, S_PGUP, S_PGDN
        .byte   X_SAVEAS, X_REDO
sel_n = * - sel_from
sel_to: .byte   K_RIGHT, K_LEFT, K_DOWN, K_UP, K_HOME, K_END, K_PGUP, K_PGDN
        .byte   CTRL('S'), CTRL('Z')

; C = 1 si la touche A s'insere dans le texte (lettres, chiffres, signes)
printable:
        cmp     #$20
        bcc     @no
        cmp     #$60
        bcc     @yes
        cmp     #$C0
        bcc     @no
        cmp     #$E0
        bcs     @no
@yes:   sec
        rts
@no:    clc
        rts

; Lettre minuscule du PETSCII ($41-$5A) -> majuscule ($C1-$DA) ; le
; reste ne change pas (X et Y gardes)
toupper:
        cmp     #$41
        bcc     @done
        cmp     #$5B
        bcs     @done
        ora     #$80
@done:  rts

; A : touche -> A : commande (C_NONE si aucune)
key_cmd:
        ldx     #kmap_n - 1
@lp:    cmp     kmap_k,x
        beq     @f
        dex
        bpl     @lp
        lda     #C_NONE
        rts
@f:     lda     kmap_c,x
        rts

kmap_k: .byte   K_LEFT, K_RIGHT, K_UP, K_DOWN, K_HOME, K_END, K_PGUP, K_PGDN
        .byte   K_CHOME, K_CEND, K_CLEFT, K_CRIGHT, K_CUP, K_CDOWN
        .byte   K_BKSP, K_DEL, K_CBKSP, K_CDEL, K_ENTER, CTRL('I'), K_ESC
        .byte   CTRL('A'), CTRL('C'), CTRL('X'), CTRL('V'), CTRL('F')
        .byte   CTRL('G'), CTRL('S'), CTRL('O'), CTRL('N'), CTRL('Q')
        .byte   CTRL('Z'), CTRL('Y'), CTRL('P'), CTRL('H')
        .byte   K_F3, K_F1, K_F8, K_ALTTAP
kmap_n = * - kmap_k
kmap_c: .byte   C_LEFT, C_RIGHT, C_UP, C_DOWN, C_HOME, C_END, C_PGUP, C_PGDN
        .byte   C_TOP, C_BOTTOM, C_WLEFT, C_WRIGHT, C_PARUP, C_PARDOWN
        .byte   C_BKSP, C_DEL, C_WBKSP, C_WDEL, C_ENTER, C_INS, C_ESC
        .byte   C_SELALL, C_COPY, C_CUT, C_PASTE, C_FIND
        .byte   C_FINDNEXT, C_SAVE, C_OPEN, C_NEW, C_QUIT
        .byte   C_UNDO, C_REDO, C_ABOUT, C_REPLACE
        .byte   C_FINDNEXT, C_KEYS, C_MENU, C_MENU
