;
; mnu.s - Barre de menus et menus deroulants, facon EDIT
;
; La barre occupe la rangee 0. C= seul (appuye puis relache) ou F8
; l'active, comme Alt ou F10 dans EDIT : les lettres d'acces s'allument,
; CRSR gauche/droite changent de menu, RETURN, CRSR bas ou la lettre
; d'acces le deroulent. Dans un menu : CRSR haut/bas choisissent, RETURN
; ou la lettre d'acces executent, CRSR gauche/droite passent au menu
; voisin, RUN/STOP ou C= referment tout. C=+lettre ouvre directement un
; menu.
;
; mnu_run rend la commande choisie (C_*, voir ed.inc) ; l'editeur
; l'execute comme si on avait tape son raccourci. Les commandes
; indisponibles (cmd_ok) sont grisees et ne peuvent pas etre choisies.
;
; Pour changer un menu, il suffit de modifier les tables a la fin :
; '&' precede la lettre d'acces, un libelle nul est un trait.

        .include "ed.inc"

        .export mnu_run, mnu_bar, mnu_alt
        .import scr_fill, scr_puts, scr_hot, scr_box, scr_shadow, scr_begin
        .import scr_flush, scr_cursor, st_hint, kbd_wait, kbd_get
        .import render_all, cmd_ok, printable, toupper

NMENU   = 4
ITEM    = 7                             ; un element : libelle, touche, commande, aide

        .bss
m_cur:  .res    1                       ; menu
m_drop: .res    1                       ; deroule
m_sel:  .res    1                       ; element choisi
m_pm:   .res    1                       ; ce qui est dessine
m_pd:   .res    1
m_x:    .res    1                       ; geometrie du menu deroule
m_w:    .res    1
m_n:    .res    1
m_i:    .res    1
m_key:  .res    1
m_tmp:  .res    1

        .code

; Lettre d'acces (en majuscule) du libelle ptr1 -> A (0 : aucune)
hotkey:
        ldy     #0
@lp:    lda     (ptr1),y
        beq     @none
        iny
        cmp     #'&'
        bne     @lp
        lda     (ptr1),y
        jmp     toupper
@none:  rts

; Longueur affichee (sans le '&') du libelle ptr1 -> A
dlen:   ldy     #0
        ldx     #0
@lp:    lda     (ptr1),y
        beq     @done
        iny
        cmp     #'&'
        beq     @lp
        inx
        bne     @lp
@done:  txa
        rts

; ptr1 = titre du menu X
title:  lda     mtit_lo,x
        sta     ptr1
        lda     mtit_hi,x
        sta     ptr1+1
        rts

; ptr2 = element m_i du menu m_cur (7 octets)
item:   ldx     m_cur
        lda     mit_lo,x
        sta     ptr2
        lda     mit_hi,x
        sta     ptr2+1
        lda     m_i
        asl     a
        asl     a
        asl     a
        sec
        sbc     m_i                     ; * 7
        clc
        adc     ptr2
        sta     ptr2
        bcc     :+
        inc     ptr2+1
:       rts

; ptr1 = mot y de l'element ptr2 (0 : libelle, 2 : touche, 5 : aide)
itemw:  lda     (ptr2),y
        sta     ptr1
        iny
        lda     (ptr2),y
        sta     ptr1+1
        rts

; ------------------------------------------------------------ mnu_bar
; Barre de menus : A = menu en surbrillance ($FF : aucun), X = lettres
; d'acces allumees (barre active)
mnu_bar:
        sta     m_tmp
        stx     m_key
        lda     #MROW
        sta     s_row
        lda     #0
        sta     s_col
        lda     #SCOLS
        sta     s_n
        lda     #A_MENU
        sta     s_attr
        lda     #' '
        jsr     scr_fill
        ldx     #0
@lp:    stx     m_i
        lda     #A_MENU
        cpx     m_tmp
        bne     :+
        lda     #A_MSEL
:       sta     s_attr
        lda     mcol,x
        sta     s_col
        jsr     title
        jsr     dlen
        clc
        adc     #2
        sta     s_n
        lda     #' '
        jsr     scr_fill
        ldx     m_i
        lda     mcol,x
        clc
        adc     #1
        sta     s_col
        jsr     title
        lda     #0                      ; lettre d'acces
        ldy     m_key
        beq     :+
        lda     #A_MHOT
        cpx     m_tmp
        bne     :+
        lda     #A_MSELH
:       sta     s_hot
        jsr     scr_hot
        ldx     m_i
        inx
        cpx     #NMENU
        bcc     @lp
        rts

; ------------------------------------------------------------ mnu_alt
; C=+lettre ($A1-$BA, voir kbd.s) : C = 0 et A = indice du menu ; sinon C = 1
mnu_alt:
        cmp     #$A1
        bcc     @no
        cmp     #$BB
        bcs     @no
        sec
        sbc     #$A0 - $40              ; la lettre, en minuscule
        jsr     toupper
        sta     m_key
        ldx     #0
@lp:    stx     m_i
        jsr     title
        jsr     hotkey
        ldx     m_i
        cmp     m_key
        beq     @yes
        inx
        cpx     #NMENU
        bcc     @lp
@no:    sec
        rts
@yes:   txa
        clc
        rts

; ------------------------------------------------------------ deroulant
; Geometrie du menu m_cur : m_x, m_w, m_n
geom:   ldx     m_cur
        lda     mnum,x
        sta     m_n
        lda     #0
        sta     tmp1                    ; libelle le plus long
        sta     tmp2                    ; touche la plus longue
        sta     m_i
@lp:    jsr     item
        ldy     #0
        jsr     itemw
        lda     ptr1+1
        beq     @nx                     ; trait
        jsr     dlen
        cmp     tmp1
        bcc     :+
        sta     tmp1
:       ldy     #2
        jsr     itemw
        jsr     strlen
        cmp     tmp2
        bcc     @nx
        sta     tmp2
@nx:    inc     m_i
        lda     m_i
        cmp     m_n
        bcc     @lp
        lda     tmp1                    ; cadre, marges, ecart
        clc
        adc     tmp2
        adc     #6
        sta     m_w
        ldx     m_cur
        lda     mcol,x
        sta     m_x
        clc                             ; ne pas deborder a droite
        adc     m_w
        cmp     #SCOLS
        bcc     :+
        lda     #SCOLS - 1
        sec
        sbc     m_w
        sta     m_x
:       rts

strlen: ldy     #0
:       lda     (ptr1),y
        beq     :+
        iny
        bne     :-
:       tya
        rts

; Dessine le menu m_cur deroule, element m_sel choisi
draw_drop:
        jsr     geom
        lda     #MROW + 1
        sta     s_row
        lda     m_x
        sta     s_col
        lda     m_w
        sta     s_n
        lda     m_n
        clc
        adc     #2
        sta     s_h
        lda     #A_MENU
        sta     s_attr
        jsr     scr_box
        lda     #0
        sta     m_i
@lp:    jsr     item
        lda     m_i
        clc
        adc     #MROW + 2
        sta     s_row
        ldy     #0
        jsr     itemw
        lda     ptr1+1
        bne     @lab
        lda     m_x                     ; trait
        sta     s_col
        lda     m_w
        sta     s_n
        lda     #A_MENU
        sta     s_attr
        lda     #G_H
        jsr     scr_fill
        lda     #1
        sta     s_n
        lda     #G_LT
        jsr     scr_fill
        lda     m_x
        clc
        adc     m_w
        sec
        sbc     #1
        sta     s_col
        lda     #G_RT
        jsr     scr_fill
        jmp     @nx
@lab:   ldy     #4                      ; disponible ?
        lda     (ptr2),y
        jsr     cmd_ok
        lda     #0
        rol     a
        sta     tmp3
        ldx     #A_MENU                 ; attribut
        lda     m_i
        cmp     m_sel
        bne     :+
        ldx     #A_MSEL
        lda     tmp3
        bne     @at
        ldx     #A_MSDIS
        bne     @at
:       lda     tmp3
        bne     @at
        ldx     #A_MDIS
@at:    stx     s_attr
        lda     m_x
        clc
        adc     #1
        sta     s_col
        lda     m_w
        sec
        sbc     #2
        sta     s_n
        lda     #' '
        jsr     scr_fill
        lda     m_x
        clc
        adc     #2
        sta     s_col
        lda     #0                      ; lettre d'acces
        ldx     tmp3
        beq     :+
        lda     #A_MHOT
        ldx     m_i
        cpx     m_sel
        bne     :+
        lda     #A_MSELH
:       sta     s_hot
        jsr     item
        ldy     #0
        jsr     itemw
        jsr     scr_hot
        jsr     item                    ; touche, cadree a droite
        ldy     #2
        jsr     itemw
        jsr     strlen
        sta     tmp1
        lda     m_x
        clc
        adc     m_w
        sec
        sbc     #2
        sec
        sbc     tmp1
        sta     s_col
        jsr     scr_puts
@nx:    inc     m_i
        lda     m_i
        cmp     m_n
        bcs     :+
        jmp     @lp
:       lda     #MROW + 1
        sta     s_row
        lda     m_x
        sta     s_col
        lda     m_w
        sta     s_n
        lda     m_n
        clc
        adc     #2
        sta     s_h
        jmp     scr_shadow

; Element suivant (A = 1) ou precedent (A = $FF) de m_sel, en sautant
; les traits
step:   sta     tmp4
        ldx     m_cur
        lda     mnum,x
        sta     m_n
        ldx     m_n                     ; au plus n essais
        stx     tmp5
@lp:    lda     m_sel
        clc
        adc     tmp4
        bpl     :+
        lda     m_n                     ; -1 : le dernier
        sec
        sbc     #1
:       cmp     m_n
        bcc     :+
        lda     #0
:       sta     m_sel
        sta     m_i
        jsr     item
        ldy     #1
        lda     (ptr2),y
        bne     @done
        dec     tmp5
        bne     @lp
@done:  rts

; ------------------------------------------------------------ mnu_run
; A : menu a derouler d'emblee, $FF : la barre seule. Rend A = commande
; choisie, C_NONE si aucune.
mnu_run:
        ldx     #0
        stx     m_drop
        stx     m_sel
        cmp     #$FF
        bne     :+
        lda     #0
        beq     :++
:       inc     m_drop
:       sta     m_cur
        lda     #$FF
        sta     m_pm
        sta     m_pd
@loop:  jsr     scr_begin
        lda     m_cur                   ; autre menu : on efface l'ancien
        cmp     m_pm
        bne     :+
        lda     m_drop
        cmp     m_pd
        beq     @draw
:       jsr     render_all
        jsr     scr_begin
        lda     m_cur
        sta     m_pm
        lda     m_drop
        sta     m_pd
@draw:  lda     m_cur
        ldx     #1
        jsr     mnu_bar
        lda     m_drop
        beq     @bar
        jsr     draw_drop
        lda     m_sel                   ; aide de l'element choisi
        sta     m_i
        jsr     item
        ldy     #5
        jsr     itemw
        jmp     @hint
@bar:   lda     #<h_bar
        sta     ptr1
        lda     #>h_bar
        sta     ptr1+1
@hint:  lda     ptr1
        ldx     ptr1+1
        jsr     st_hint
        lda     #SROWS                  ; curseur cache
        jsr     scr_cursor

        jsr     kbd_wait
        beq     :+
        jmp     @none                   ; C= seul : on referme
:       jsr     kbd_get
        sta     m_key
        cmp     #K_ESC
        bne     :+
        jmp     @none
:       cmp     #K_F8
        bne     :+
        jmp     @none
:       jsr     mnu_alt
        bcs     :+
        sta     m_cur
        lda     #1
        sta     m_drop
        lda     #0
        sta     m_sel
        jmp     @loop
:       lda     m_key
        cmp     #K_LEFT
        bne     :+
        dec     m_cur
        bpl     @first
        lda     #NMENU - 1
        sta     m_cur
        jmp     @first
:       cmp     #K_RIGHT
        bne     @nolr
        inc     m_cur
        lda     m_cur
        cmp     #NMENU
        bcc     @first
        lda     #0
        sta     m_cur
@first: lda     #0
        sta     m_sel
        jmp     @loop
@nolr:  lda     m_drop
        bne     @in
        ; barre seule
        lda     m_key
        cmp     #K_ENTER
        beq     @open
        cmp     #K_DOWN
        beq     @open
        cmp     #K_UP
        beq     @open
        jsr     printable
        bcc     @back
        lda     m_key
        jsr     toupper
        sta     m_key
        ldx     #0
:       stx     m_i
        jsr     title
        jsr     hotkey
        ldx     m_i
        cmp     m_key
        bne     @nx
        stx     m_cur
@open:  lda     #1
        sta     m_drop
        lda     #0
        sta     m_sel
        jmp     @loop
@nx:    inx
        cpx     #NMENU
        bcc     :-
@back:  jmp     @loop
@in:    ; menu deroule
        lda     m_key
        cmp     #K_DOWN
        bne     :+
        lda     #1
        jsr     step
        jmp     @loop
:       cmp     #K_UP
        bne     :+
        lda     #$FF
        jsr     step
        jmp     @loop
:       cmp     #K_ENTER
        bne     @letter
        lda     m_sel
        sta     m_i
        jsr     item
        ldy     #4
        lda     (ptr2),y
        sta     m_key
        jsr     cmd_ok
        bcc     @back
        lda     m_key
        rts
@letter:jsr     printable
        bcc     @back
        lda     m_key
        jsr     toupper
        sta     m_key
        ldx     m_cur
        lda     mnum,x
        sta     m_n
        lda     #0
        sta     m_i
@ll:    jsr     item
        ldy     #0
        jsr     itemw
        lda     ptr1+1
        beq     @lnx
        jsr     hotkey
        cmp     m_key
        bne     @lnx
        lda     m_i
        sta     m_sel
        ldy     #4
        lda     (ptr2),y
        sta     m_tmp
        jsr     cmd_ok
        bcc     @lnx
        lda     m_tmp
        rts
@lnx:   inc     m_i
        lda     m_i
        cmp     m_n
        bcc     @ll
        jmp     @loop
@none:  lda     #C_NONE
        rts

; ============================================================ les menus
        .rodata

h_bar:  .byte   "RETURN=Menu  STOP=Annuler  CRSR=Suivant", 0

mcol:   .byte   1, 10, 19, 33           ; colonne de chaque titre
mnum:   .byte   6, 9, 3, 3              ; nombre d'elements
mtit_lo:.byte   <t_file, <t_edit, <t_search, <t_help
mtit_hi:.byte   >t_file, >t_edit, >t_search, >t_help
mit_lo: .byte   <m_file, <m_edit, <m_search, <m_help
mit_hi: .byte   >m_file, >m_edit, >m_search, >m_help

t_file:   .byte "&Fichier", 0
t_edit:   .byte "&Edition", 0
t_search: .byte "&Recherche", 0
t_help:   .byte "&Aide", 0

.macro  mitem   label, key, cmd, help
        .word   label, key
        .byte   cmd
        .word   help
.endmacro
.macro  msep
        .word   0, 0
        .byte   0
        .word   0
.endmacro

m_file: mitem   l_new,  k_n,  C_NEW,    h_new
        mitem   l_open, k_o,  C_OPEN,   h_open
        mitem   l_save, k_s,  C_SAVE,   h_save
        mitem   l_saveas, k_ss, C_SAVEAS, h_saveas
        msep
        mitem   l_quit, k_q,  C_QUIT,   h_quit
m_edit: mitem   l_undo, k_z,  C_UNDO,   h_undo
        mitem   l_redo, k_y,  C_REDO,   h_redo
        msep
        mitem   l_cut,  k_x,  C_CUT,    h_cut
        mitem   l_copy, k_c,  C_COPY,   h_copy
        mitem   l_paste, k_v, C_PASTE,  h_paste
        mitem   l_clear, k_inst, C_CLEAR, h_clear
        msep
        mitem   l_all,  k_a,  C_SELALL, h_all
m_search:
        mitem   l_find, k_f,  C_FIND,   h_find
        mitem   l_next, k_f3, C_FINDNEXT, h_next
        mitem   l_repl, k_h,  C_REPLACE, h_repl
m_help: mitem   l_keys, k_f1, C_KEYS,   h_keys
        msep
        mitem   l_about, k_p, C_ABOUT,  h_about

l_new:    .byte "&Nouveau", 0
l_open:   .byte "&Ouvrir...", 0
l_save:   .byte "&Enregistrer", 0
l_saveas: .byte "En&registrer sous...", 0
l_quit:   .byte "&Quitter", 0
l_undo:   .byte "&Annuler", 0
l_redo:   .byte "&Refaire", 0
l_cut:    .byte "Co&uper", 0
l_copy:   .byte "&Copier", 0
l_paste:  .byte "C&oller", 0
l_clear:  .byte "&Effacer", 0
l_all:    .byte "&Tout selectionner", 0
l_find:   .byte "&Chercher...", 0
l_next:   .byte "&Poursuivre la recherche", 0
l_repl:   .byte "&Remplacer...", 0
l_keys:   .byte "&Clavier", 0
l_about:  .byte "&A propos de...", 0

k_n:    .byte "Ctrl+N", 0
k_o:    .byte "Ctrl+O", 0
k_s:    .byte "Ctrl+S", 0
k_ss:   .byte "Maj+Ctrl+S", 0
k_q:    .byte "Ctrl+Q", 0
k_z:    .byte "Ctrl+Z", 0
k_y:    .byte "Ctrl+Y", 0
k_x:    .byte "Ctrl+X", 0
k_c:    .byte "Ctrl+C", 0
k_v:    .byte "Ctrl+V", 0
k_inst: .byte "INST", 0
k_a:    .byte "Ctrl+A", 0
k_f:    .byte "Ctrl+F", 0
k_f3:   .byte "F3", 0
k_h:    .byte "Ctrl+H", 0
k_f1:   .byte "F1", 0
k_p:    .byte "Ctrl+P", 0

h_new:    .byte "Commence un nouveau document", 0
h_open:   .byte "Charge un fichier existant", 0
h_save:   .byte "Enregistre le document sous son nom", 0
h_saveas: .byte "Enregistre sous un autre nom", 0
h_quit:   .byte "Quitte ED et revient au BASIC", 0
h_undo:   .byte "Annule la derniere modification", 0
h_redo:   .byte "Refait ce qui a ete annule", 0
h_cut:    .byte "Coupe la selection", 0
h_copy:   .byte "Copie la selection", 0
h_paste:  .byte "Insere le presse-papiers", 0
h_clear:  .byte "Supprime la selection sans la copier", 0
h_all:    .byte "Selectionne tout le texte", 0
h_find:   .byte "Cherche le texte specifie", 0
h_next:   .byte "Cherche l'occurrence suivante", 0
h_repl:   .byte "Remplace un texte par un autre", 0
h_keys:   .byte "Liste des raccourcis clavier", 0
h_about:  .byte "Version d'ED et memoire utilisee", 0
