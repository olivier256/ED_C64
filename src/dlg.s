;
; dlg.s - Boites de dialogue modales en mode texte, facon EDIT
;
; Deux sortes de boites, dessinees par-dessus l'ecran, avec une ombre.
; Elles ne connaissent rien de l'editeur : elles n'utilisent que scr.s
; pour dessiner et kbd.s pour lire les touches. L'appelant redessine
; l'ecran apres coup.
;
; dlg_box : un message et une rangee de boutons. Parametres :
;   db_title : titre, sur la bordure haute (m_erreur : en rouge)
;   db_text  : lignes de texte separees par RETURN (8 lignes au plus)
;   db_btns  : adresse d'une table d'adresses de libelles ; la premiere
;              lettre d'un libelle sert de raccourci
;   db_n     : nombre de boutons ; db_def : bouton choisi au depart ;
;   db_esc   : indice rendu par RUN/STOP. Rend A = bouton choisi.
;   RETURN ou Espace valident le bouton choisi ; <-, CRSR droite et bas
;   passent au suivant, Maj+<-, CRSR gauche et haut au precedent ; la
;   premiere lettre d'un bouton le valide d'un coup (s'il y en a
;   plusieurs). Le tampon clavier est vide a l'ouverture.
;
; dlg_run : boite faite d'elements (16 octets chacun, voir les C_ et DC_
;   ci-dessous) : textes, champs de saisie, cases a cocher, listes et
;   boutons. A/X : adresse de la description (D_ ci-dessous). <- et
;   Maj+<- : element suivant / precedent. RETURN : bouton actif, sinon
;   bouton par defaut. RUN/STOP : bouton Annuler. Sur un bouton ou une
;   case, les fleches passent a l'element voisin, Espace actionne. Les
;   boutons sont places sur la rangee qui suit le trait (D_SEP), a
;   intervalles reguliers. Un hook optionnel (D_HOOK) est appele quand on
;   valide (A = DE_ENTER, X = element ; il rend C = 1 pour fermer) et
;   quand l'element choisi d'une liste change (A = DE_MOVE). Rend A =
;   indice du bouton, ou D_CANCEL.
;
; dlg_avoid : rangee d'ecran que la boite ne doit pas couvrir (le texte
; trouve, pendant un remplacement), ou $FF : la boite est alors centree.

        .include "ed.inc"

        .export dlg_box, dlg_run, dlg_fset, st_hint, dlg_avoid
        .export db_title, db_text, db_btns, db_n, db_def, db_esc, m_erreur
        .export ctl_ptr
        .import scr_fill, scr_puts, scr_attr, scr_box, scr_shadow, scr_begin
        .import scr_flush, scr_cursor, scr_over, kbd_wait, kbd_get
        .import kbd_pending, printable, toupper, sbar_bg

; Description d'une boite
D_TITLE = 0
D_H     = 2
D_W     = 3
D_SEP   = 4
D_CTL   = 5
D_NC    = 7
D_FOCUS = 8
D_DEF   = 9
D_CANCEL= 10
D_HOOK  = 11
        .exportzp D_TITLE, D_H, D_W, D_SEP, D_CTL, D_NC, D_FOCUS, D_DEF
        .exportzp D_CANCEL, D_HOOK

; Un element (16 octets)
F_TYPE  = 0
F_ROW   = 1
F_COL   = 2
F_W     = 3
F_H     = 4
F_TEXT  = 5
F_BUF   = 7
F_MAX   = 9
F_VAL   = 10
F_TOP   = 11
F_N     = 12
F_ITEM  = 13
F_RO    = 15
        .exportzp F_TYPE, F_ROW, F_COL, F_W, F_H, F_TEXT, F_BUF, F_MAX
        .exportzp F_VAL, F_TOP, F_N, F_ITEM, F_RO

DC_TEXT = 0
DC_EDIT = 1
DC_CHECK= 2
DC_LIST = 3
DC_BTN  = 4
DE_ENTER= 1
DE_MOVE = 2
        .exportzp DC_TEXT, DC_EDIT, DC_CHECK, DC_LIST, DC_BTN
        .exportzp DE_ENTER, DE_MOVE

        .bss
dlg_avoid: .res 1
db_title:  .res 2
db_text:   .res 2
db_btns:   .res 2
db_n:      .res 1
db_def:    .res 1
db_esc:    .res 1
b_nl:      .res 1                       ; lignes du texte
b_line:    .res 16                      ; debut de chaque ligne
b_len:     .res 8
b_mw:      .res 1
b_bw:      .res 1
b_w:       .res 1
b_h:       .res 1
b_r0:      .res 1
b_c0:      .res 1
b_rb:      .res 1
b_sel:     .res 1
b_bx:      .res 4
b_key:     .res 1
r0:        .res 1                       ; coin de la boite en cours
c0:        .res 1
cr:        .res 1                       ; curseur
cc:        .res 1
k:         .res 1
t:         .res 1
t2:        .res 1
moved:     .res 1
linebuf:   .res SCOLS + 1
d_sav:     .res 2

        .code

; ------------------------------------------------------------ outils
; Aide dans la barre d'etat (A/X : texte) ; l'editeur devra la redessiner
st_hint:
        sta     ptr1
        stx     ptr1+1
        lda     #1
        sta     scr_over
        lda     #SROW
        sta     s_row
        lda     #0
        sta     s_col
        lda     #SCOLS
        sta     s_n
        lda     #C_CYAN
        sta     sbar_bg
        lda     #A_STAT
        sta     s_attr
        lda     #' '
        jsr     scr_fill
        lda     #1
        sta     s_col
        jmp     scr_puts

; Longueur de la chaine ptr1 -> A
strlen: ldy     #0
:       lda     (ptr1),y
        beq     :+
        iny
        bne     :-
:       tya
        rts

; Place une boite de A rangees (ombre comprise) : centree, ou bien
; au-dessous ou au-dessus de la rangee dlg_avoid -> A
place_row:
        sta     t
        lda     #SROWS - 1
        sec
        sbc     t
        lsr     a
        bne     :+
        lda     #1
:       sta     t2                      ; r0
        lda     dlg_avoid
        cmp     #$FF
        beq     @done
        cmp     t2                      ; avoid dans [r0, r0 + h] ?
        bcc     @done
        lda     t2
        clc
        adc     t
        cmp     dlg_avoid
        bcc     @done
        lda     dlg_avoid               ; au-dessous si ca tient
        clc
        adc     #2
        clc
        adc     t
        cmp     #SROWS - 1
        bcs     :+
        lda     dlg_avoid
        clc
        adc     #2
        sta     t2
        jmp     @done
:       lda     dlg_avoid               ; sinon au-dessus
        sec
        sbc     #2
        sec
        sbc     t
        bcc     @done
        cmp     #1
        bcc     @done
        sta     t2
@done:  lda     t2
        rts

; Cadre (r0, c0, s_h, s_n), titre ptr1 (rouge si m_erreur), trait en
; rangee A (0 : aucun)
frame:  sta     t
        lda     ptr1
        pha
        lda     ptr1+1
        pha
        lda     r0
        sta     s_row
        lda     c0
        sta     s_col
        lda     #A_DLG
        sta     s_attr
        jsr     scr_box
        lda     t
        beq     @title
        clc
        adc     r0
        sta     s_row
        lda     c0
        sta     s_col
        lda     #G_H
        jsr     scr_fill                ; (s_n : la largeur)
        lda     s_n
        pha
        lda     #1
        sta     s_n
        lda     #G_LT
        jsr     scr_fill
        pla
        pha
        clc
        adc     c0
        sec
        sbc     #1
        sta     s_col
        lda     #G_RT
        jsr     scr_fill
        pla
        sta     s_n
@title: pla
        sta     ptr1+1
        pla
        sta     ptr1
        jsr     strlen
        beq     @done
        sta     t
        lda     s_n                     ; largeur
        pha
        ldx     #A_DLG
        lda     ptr1
        cmp     #<m_erreur
        bne     :+
        lda     ptr1+1
        cmp     #>m_erreur
        bne     :+
        ldx     #A_DERR
:       stx     s_attr
        pla
        pha
        sec                             ; c = c0 + (w - tl - 2) / 2
        sbc     t
        sec
        sbc     #2
        lsr     a
        clc
        adc     c0
        sta     s_col
        lda     r0
        sta     s_row
        lda     t
        clc
        adc     #2
        sta     s_n
        lda     #' '
        jsr     scr_fill
        inc     s_col
        jsr     scr_puts
        pla
        sta     s_n
@done:  lda     #A_DLG
        sta     s_attr
        rts

; Bouton "< libelle >" en (s_row, s_col), libelle ptr1 ; A : bit 0 =
; actif (crochets en blanc), bit 1 = premiere lettre mise en valeur.
; Rend s_col apres le bouton.
button: sta     t2
        lda     s_col
        sta     t
        lda     #A_DLG
        sta     s_attr
        lda     ptr1
        pha
        lda     ptr1+1
        pha
        lda     #<s_open
        sta     ptr1
        lda     #>s_open
        sta     ptr1+1
        jsr     scr_puts
        pla
        sta     ptr1+1
        pla
        sta     ptr1
        jsr     scr_puts
        lda     #<s_close
        sta     ptr1
        lda     #>s_close
        sta     ptr1+1
        jsr     scr_puts
        lda     s_col                   ; apres le bouton
        pha
        lda     #1
        sta     s_n
        lda     t2
        and     #1
        beq     @hot
        lda     #A_DBDEF                ; crochets en blanc
        sta     s_attr
        lda     t
        sta     s_col
        jsr     scr_attr
        pla
        pha
        sec
        sbc     #1
        sta     s_col
        jsr     scr_attr
@hot:   lda     t2
        and     #2
        beq     @done
        lda     t
        clc
        adc     #2
        sta     s_col
        lda     #A_MHOT
        sta     s_attr
        jsr     scr_attr
@done:  pla
        sta     s_col
        lda     #A_DLG
        sta     s_attr
        rts

; ============================================================ dlg_box
dlg_box:
@flush: jsr     kbd_pending             ; touches tapees trop tot : oubliees
        beq     :+
        jsr     kbd_get
        jmp     @flush
:       ; decoupage du texte en lignes
        lda     db_text
        sta     ptr1
        lda     db_text+1
        sta     ptr1+1
        lda     #0
        sta     b_nl
        sta     b_mw
@line:  ldx     b_nl
        txa
        asl     a
        tax
        lda     ptr1
        sta     b_line,x
        lda     ptr1+1
        sta     b_line+1,x
        ldy     #0
:       lda     (ptr1),y
        beq     :+
        cmp     #13
        beq     :+
        iny
        bne     :-
:       tya
        ldx     b_nl
        sta     b_len,x
        cmp     b_mw
        bcc     :+
        sta     b_mw
:       inc     b_nl
        lda     (ptr1),y
        beq     @split
        lda     b_nl
        cmp     #8
        bcs     @split
        iny                             ; ligne suivante
        tya
        clc
        adc     ptr1
        sta     ptr1
        bcc     @line
        inc     ptr1+1
        jmp     @line
@split: ; largeur des boutons : 2 * (n - 1) + somme (longueur + 4)
        lda     db_n
        sec
        sbc     #1
        asl     a
        sta     b_bw
        ldx     #0
@bw:    stx     t
        jsr     btn_ptr
        jsr     strlen
        clc
        adc     #4
        adc     b_bw
        sta     b_bw
        ldx     t
        inx
        cpx     db_n
        bcc     @bw
        ; w = max(mw, bw, titre + 6) + 4, au plus SCOLS - 2
        lda     b_mw
        cmp     b_bw
        bcs     :+
        lda     b_bw
:       sta     b_w
        lda     db_title
        sta     ptr1
        lda     db_title+1
        sta     ptr1+1
        jsr     strlen
        clc
        adc     #6
        cmp     b_w
        bcc     :+
        sta     b_w
:       lda     b_w
        clc
        adc     #4
        cmp     #SCOLS - 2
        bcc     :+
        lda     #SCOLS - 2
:       sta     b_w
        lda     b_nl                    ; h = lignes + 6
        clc
        adc     #6
        sta     b_h
        jsr     place_row
        sta     r0
        lda     #SCOLS                  ; c0 = (SCOLS - w) / 2 - 1
        sec
        sbc     b_w
        lsr     a
        beq     :+
        sec
        sbc     #1
:       sta     c0
        lda     r0
        clc
        adc     b_h
        sec
        sbc     #2
        sta     b_rb
        lda     db_def
        sta     b_sel

@loop:  jsr     scr_begin
        lda     b_h
        sta     s_h
        lda     b_w
        sta     s_n
        lda     db_title
        sta     ptr1
        lda     db_title+1
        sta     ptr1+1
        lda     b_h
        sec
        sbc     #3
        jsr     frame
        ldx     #0                      ; texte
@txt:   cpx     b_nl
        bcs     @btns
        stx     t
        txa
        asl     a
        tay
        lda     b_line,y
        sta     ptr1
        lda     b_line+1,y
        sta     ptr1+1
        lda     b_w                     ; au plus w - 4 caracteres
        sec
        sbc     #4
        cmp     b_len,x
        bcc     :+
        lda     b_len,x
:       tay
        lda     #0
        sta     linebuf,y
        dey
        bmi     :++
:       lda     (ptr1),y
        sta     linebuf,y
        dey
        bpl     :-
:       lda     #<linebuf
        sta     ptr1
        lda     #>linebuf
        sta     ptr1+1
        lda     t
        clc
        adc     r0
        adc     #2
        sta     s_row
        lda     c0
        clc
        adc     #2
        sta     s_col
        lda     #A_DLG
        sta     s_attr
        jsr     scr_puts
        ldx     t
        inx
        bne     @txt
@btns:  lda     b_w                     ; boutons
        sec
        sbc     b_bw
        lsr     a
        clc
        adc     c0
        sta     s_col
        ldx     #0
@bl:    stx     k
        lda     s_col
        sta     b_bx,x
        jsr     btn_ptr
        lda     b_rb
        sta     s_row
        ldx     k
        lda     #0
        cpx     b_sel
        bne     :+
        lda     #1
:       ldy     db_n
        cpy     #2
        bcc     :+
        ora     #2
:       jsr     button
        inc     s_col                   ; ecart de 2
        inc     s_col
        ldx     k
        inx
        cpx     db_n
        bcc     @bl
        lda     r0                      ; ombre
        sta     s_row
        lda     c0
        sta     s_col
        lda     b_h
        sta     s_h
        lda     b_w
        sta     s_n
        jsr     scr_shadow
        lda     #<h_many
        ldx     #>h_many
        ldy     db_n
        cpy     #2
        bcs     :+
        lda     #<h_one
        ldx     #>h_one
:       jsr     st_hint
        ldx     b_sel
        lda     b_bx,x
        clc
        adc     #2
        tax
        lda     b_rb
        jsr     scr_cursor

        jsr     kbd_wait
        beq     :+
        jmp     @loop                   ; C= seul : sans effet ici
:       jsr     kbd_get
        sta     b_key
        cmp     #K_ENTER
        beq     @ok
        cmp     #' '
        beq     @ok
        cmp     #K_ESC
        bne     :+
        lda     db_esc
        rts
:       cmp     #K_TAB
        beq     @next
        cmp     #K_RIGHT
        beq     @next
        cmp     #K_DOWN
        beq     @next
        cmp     #K_STAB
        beq     @prev
        cmp     #K_LEFT
        beq     @prev
        cmp     #K_UP
        beq     @prev
        lda     db_n                    ; premiere lettre d'un bouton
        cmp     #2
        bcc     @back
        lda     b_key
        jsr     printable
        bcc     @back
        lda     b_key
        jsr     toupper
        sta     b_key
        ldx     #0
:       stx     t
        jsr     btn_ptr
        ldy     #0
        lda     (ptr1),y
        jsr     toupper
        cmp     b_key
        beq     @letter
        ldx     t
        inx
        cpx     db_n
        bcc     :-
@back:  jmp     @loop
@letter:lda     t
        rts
@ok:    lda     b_sel
        rts
@next:  inc     b_sel
        lda     b_sel
        cmp     db_n
        bcc     @back
        lda     #0
        sta     b_sel
        jmp     @loop
@prev:  dec     b_sel
        bpl     @back
        ldx     db_n
        dex
        stx     b_sel
        jmp     @loop

; ptr1 = libelle du bouton X
btn_ptr:txa
        asl     a
        tay
        lda     db_btns
        sta     ptr4
        lda     db_btns+1
        sta     ptr4+1
        lda     (ptr4),y
        sta     ptr1
        iny
        lda     (ptr4),y
        sta     ptr1+1
        rts

; ============================================================ dlg_run
;
; Etat propre a chaque sorte d'element :
;   DC_EDIT : F_VAL = position du curseur, F_TOP = premier caractere
;             visible, F_RO = 1 tant que tout le texte est selectionne
;             (la frappe le remplace, comme dans EDIT)
;   DC_LIST : F_VAL = element choisi, F_TOP = premier element visible

; c_ptr = element X de la boite d_ptr (X garde)
ctl_ptr:
        txa
        pha
        ldy     #D_CTL
        lda     (d_ptr),y
        sta     c_ptr
        iny
        lda     (d_ptr),y
        sta     c_ptr+1
        txa
        asl     a
        asl     a
        asl     a
        asl     a
        clc
        adc     c_ptr
        sta     c_ptr
        bcc     :+
        inc     c_ptr+1
:       pla
        tax
        rts

; A = champ y de l'element c_ptr
.macro  getc    off
        ldy     #off
        lda     (c_ptr),y
.endmacro
.macro  putc    off
        ldy     #off
        sta     (c_ptr),y
.endmacro

; Rangees visibles d'une liste -> A
lrows:  getc    F_H
        sec
        sbc     #2
        rts

; Ramene l'element choisi d'une liste dans la partie visible
lshow:  jsr     lrows
        sta     t
        getc    F_N                     ; val dans [0, n - 1]
        beq     @zero
        sec
        sbc     #1
        sta     t2                      ; n - 1
        getc    F_VAL
        bmi     @zero
        cmp     t2
        bcc     :+
        beq     :+
        lda     t2
        putc    F_VAL
:       getc    F_RO
        beq     @sel
        ; lecture seule : top dans [0, n - rangees]
        getc    F_N
        sec
        sbc     t
        bcs     :+
        lda     #0
:       sta     t2
        getc    F_TOP
        bmi     @t0
        cmp     t2
        bcc     @done
        lda     t2
        putc    F_TOP
        rts
@t0:    lda     #0
        putc    F_TOP
@done:  rts
@zero:  lda     #0
        putc    F_VAL
        putc    F_TOP
        rts
@sel:   getc    F_TOP                   ; val < top : top = val
        sta     t2
        getc    F_VAL
        cmp     t2
        bcs     :+
        putc    F_TOP
        rts
:       sec                             ; val >= top + rangees
        sbc     t
        bcc     @done
        cmp     t2
        bcc     @done
        clc
        adc     #1
        putc    F_TOP
        rts

; Barre de defilement : colonne s_col, rangees s_row .. + t2 - 1, pave
; selon A / tmp1 (position / maximum)
sbar:   sta     tmp2                    ; position
        lda     t2
        sta     tmp3                    ; rangees
        lda     #0
        sta     tmp4                    ; k = pos * (n - 1) / max
        lda     tmp1
        beq     @draw
        lda     tmp3
        sec
        sbc     #1
        sta     tmp5
        lda     #0                      ; produit pos * (n - 1) sur 16 bits
        sta     w1
        sta     w1+1
        ldx     tmp5
        beq     @div
:       clc
        lda     w1
        adc     tmp2
        sta     w1
        bcc     :+
        inc     w1+1
:       dex
        bne     :--
@div:   ldx     #0
:       lda     w1+1
        bne     :+
        lda     w1
        cmp     tmp1
        bcc     @kd
:       sec
        lda     w1
        sbc     tmp1
        sta     w1
        bcs     :+
        dec     w1+1
:       inx
        bne     :---
@kd:    stx     tmp4
        lda     tmp3
        sec
        sbc     #1
        cmp     tmp4
        bcs     @draw
        sta     tmp4
@draw:  lda     #1
        sta     s_n
        lda     #A_DLG
        sta     s_attr
        lda     s_row
        pha
        ldx     tmp3
:       txa
        pha
        lda     #G_SH
        jsr     scr_fill
        inc     s_row
        pla
        tax
        dex
        bne     :-
        pla
        sta     s_row
        clc
        adc     tmp4
        sta     s_row
        lda     #A_THUMB
        sta     s_attr
        lda     #' '
        jmp     scr_fill

; Dessine l'element X ; s'il est actif (focus), place cr, cc
draw_ctl:
        stx     k
        jsr     ctl_ptr
        getc    F_ROW
        clc
        adc     r0
        sta     s_row
        getc    F_COL
        clc
        adc     c0
        sta     s_col
        lda     #A_DLG
        sta     s_attr
        getc    F_TYPE
        cmp     #DC_TEXT
        bne     :+
        jmp     d_text
:       cmp     #DC_EDIT
        bne     :+
        jmp     d_edit
:       cmp     #DC_CHECK
        bne     :+
        jmp     d_check
:       cmp     #DC_LIST
        bne     :+
        jmp     d_list
:       jmp     d_btn

focused:ldy     #D_FOCUS                ; Z = 1 si l'element k est actif
        lda     (d_ptr),y
        cmp     k
        rts

d_text: getc    F_TEXT
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        getc    F_W                     ; largeur fixe : on efface d'abord
        beq     :+
        sta     s_n
        lda     s_col
        pha
        lda     #' '
        jsr     scr_fill
        pla
        sta     s_col
:       jmp     scr_puts

d_edit: ; cadre autour du champ
        lda     s_row
        pha
        lda     s_col
        pha
        dec     s_row
        dec     s_col
        getc    F_W
        clc
        adc     #2
        sta     s_n
        lda     #3
        sta     s_h
        jsr     scr_box
        pla
        sta     s_col
        pla
        sta     s_row
        getc    F_BUF
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     strlen
        sta     t2                      ; longueur
        getc    F_TOP
        sta     t                       ; j = top + i
        lda     #1
        sta     s_n
        ldx     #0
@lp:    txa
        pha
        getc    F_W
        sta     tmp1
        pla
        tax
        cpx     tmp1
        bcs     @cur
        lda     t
        cmp     t2
        bcs     @blank
        getc    F_RO                    ; tout selectionne : en negatif
        beq     :+
        lda     #A_DFSEL
        bne     :++
:       lda     #A_DLG
:       sta     s_attr
        ldy     t
        lda     (ptr1),y
        jmp     @put
@blank: lda     #A_DLG
        sta     s_attr
        lda     #' '
@put:   stx     tmp2
        jsr     scr_fill
        ldx     tmp2
        inc     s_col
        inc     t
        inx
        bne     @lp
@cur:   jsr     focused
        bne     :+
        getc    F_ROW
        clc
        adc     r0
        sta     cr
        getc    F_VAL
        sec
        ldy     #F_TOP
        sbc     (c_ptr),y
        clc
        ldy     #F_COL
        adc     (c_ptr),y
        adc     c0
        sta     cc
:       rts

d_check:getc    F_VAL
        bne     :+
        lda     #<s_unch
        ldx     #>s_unch
        bne     :++
:       lda     #<s_chk
        ldx     #>s_chk
:       sta     ptr1
        stx     ptr1+1
        jsr     scr_puts
        getc    F_TEXT
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     scr_puts
        jsr     focused
        bne     :+
        getc    F_ROW
        clc
        adc     r0
        sta     cr
        getc    F_COL
        clc
        adc     c0
        adc     #1
        sta     cc
:       rts

d_list: lda     s_row
        pha
        lda     s_col
        pha
        getc    F_W
        sta     s_n
        getc    F_H
        sta     s_h
        jsr     scr_box
        pla
        sta     s_col
        pla
        sta     s_row
        jsr     lshow
        jsr     lrows
        sta     t2                      ; rangees
        lda     #0
        sta     t
@row:   lda     t
        cmp     t2
        bcc     :+
        jmp     @bar
:       ; efface la rangee (sans le cadre ni la barre)
        lda     s_row
        pha
        lda     s_col
        pha
        lda     s_row
        clc
        adc     t
        adc     #1
        sta     s_row
        inc     s_col
        getc    F_W
        sec
        sbc     #3
        sta     s_n
        lda     #A_DLG
        sta     s_attr
        lda     #' '
        jsr     scr_fill
        pla
        sta     s_col
        pla
        sta     s_row
        ; element j = top + t
        getc    F_TOP
        clc
        adc     t
        sta     tmp5
        getc    F_N
        cmp     tmp5
        bcs     :+
        jmp     @nx
:       bne     @fx4
       jmp     @nx
@fx4:
        ; son libelle, coupe a w - 5
        getc    F_ITEM
        sta     ptr4
        iny
        lda     (c_ptr),y
        sta     ptr4+1
        lda     tmp5
        asl     a
        tay
        lda     (ptr4),y
        sta     ptr1
        iny
        lda     (ptr4),y
        sta     ptr1+1
        getc    F_W
        sec
        sbc     #5
        sta     tmp6
        ldy     #0
:       cpy     tmp6
        bcs     :+
        lda     (ptr1),y
        beq     :+
        sta     linebuf,y
        iny
        bne     :-
:       lda     #0
        sta     linebuf,y
        lda     #A_DLG                  ; attribut : choisi et actif
        sta     s_attr
        getc    F_VAL
        cmp     tmp5
        bne     :+
        getc    F_RO
        bne     :+
        jsr     focused
        bne     :+
        lda     #A_DLSEL
        sta     s_attr
:       lda     s_row
        pha
        lda     s_col
        pha
        lda     s_row
        clc
        adc     t
        adc     #1
        sta     s_row
        inc     s_col
        inc     s_col
        lda     #<linebuf
        sta     ptr1
        lda     #>linebuf
        sta     ptr1+1
        jsr     scr_puts
        pla
        sta     s_col
        pla
        sta     s_row
        getc    F_VAL                   ; curseur sur l'element choisi
        cmp     tmp5
        bne     @nx
        jsr     focused
        bne     @nx
        lda     s_row
        clc
        adc     t
        adc     #1
        sta     cr
        lda     s_col
        clc
        adc     #2
        sta     cc
@nx:    inc     t
        jmp     @row
@bar:   ; barre de defilement dans la colonne w - 2
        lda     s_row
        pha
        lda     s_col
        pha
        inc     s_row
        getc    F_W
        clc
        adc     s_col
        sec
        sbc     #2
        sta     s_col
        getc    F_RO
        beq     :+
        getc    F_N                     ; lecture seule : top / (n - rangees)
        sec
        sbc     t2
        bcs     *+4
        lda     #0
        sta     tmp1
        getc    F_TOP
        jmp     @sb
:       getc    F_N                     ; sinon : val / (n - 1)
        beq     @sb0
        sec
        sbc     #1
@sb0:   sta     tmp1
        getc    F_VAL
@sb:    jsr     sbar
        pla
        sta     s_col
        pla
        sta     s_row
        jsr     focused                 ; actif sans choix : en haut
        bne     @done
        getc    F_RO
        bne     :+
        getc    F_N
        bne     @done
:       lda     s_row
        clc
        adc     #1
        sta     cr
        lda     s_col
        clc
        adc     #2
        sta     cc
@done:  rts

d_btn:  getc    F_TEXT
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        lda     s_row
        sta     tmp5
        lda     s_col
        sta     tmp6
        ldx     #0
        jsr     focused
        bne     :+
        ldx     #1
:       txa
        jsr     button
        jsr     focused
        bne     :+
        lda     tmp5
        sta     cr
        lda     tmp6
        clc
        adc     #2
        sta     cc
:       rts

; L'element X peut-il etre actif ? Z = 0 si oui
focusable:
        jsr     ctl_ptr
        getc    F_TYPE
        rts

; Rend l'element X actif
set_focus:
        txa
        ldy     #D_FOCUS
        sta     (d_ptr),y
        jsr     ctl_ptr
        getc    F_TYPE
        cmp     #DC_EDIT
        bne     @done
        lda     #1                      ; tout le texte selectionne
        putc    F_RO
        jmp     fset_end
@done:  rts

; Curseur du champ c_ptr en fin de texte, top pour qu'il soit visible
fset_end:
        getc    F_BUF
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     strlen
        putc    F_VAL
        sta     t
        getc    F_W
        sec
        sbc     #1
        sta     t2                      ; w - 1
        lda     t
        cmp     t2
        bcc     :+
        beq     :+
        sec
        sbc     t2
        putc    F_TOP
        rts
:       lda     #0
        putc    F_TOP
        rts

; Element suivant (A = 1) ou precedent (A = $FF) qui peut etre actif
next_focus:
        sta     t
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
@lp:    txa
        clc
        adc     t
        bpl     :+
        ldy     #D_NC
        lda     (d_ptr),y
        sec
        sbc     #1
:       ldy     #D_NC
        cmp     (d_ptr),y
        bcc     :+
        lda     #0
:       tax
        jsr     focusable
        beq     @lp
        jmp     set_focus

; Change le texte du champ c_ptr : copie de ptr1 (au plus F_MAX), tout
; selectionne, curseur a la fin
dlg_fset:
        getc    F_BUF
        sta     ptr2
        iny
        lda     (c_ptr),y
        sta     ptr2+1
        getc    F_MAX
        sta     t
        ldy     #0
:       cpy     t
        bcs     :+
        lda     (ptr1),y
        beq     :+
        sta     (ptr2),y
        iny
        bne     :-
:       lda     #0
        sta     (ptr2),y
        lda     #1
        putc    F_RO
        jmp     fset_end

; Touche A pour le champ c_ptr
edit_key:
        sta     k
        getc    F_BUF
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     strlen
        sta     t2                      ; n
        lda     k
        jsr     printable
        bcc     @notp
        getc    F_RO                    ; tout selectionne : remplace
        beq     :+
        lda     #0
        tay
        sta     (ptr1),y
        sta     t2
        putc    F_VAL
        putc    F_TOP
:       getc    F_MAX
        cmp     t2
        bcs     @fx3
        jmp     @end
@fx3:
        bne     @fx2
        jmp     @end
@fx2:
        ; decale [val, n] d'un cran a droite, puis le caractere en val
        ldy     t2
:       lda     (ptr1),y
        iny
        sta     (ptr1),y
        dey
        tya
        ldy     #F_VAL
        cmp     (c_ptr),y
        beq     :+
        tay
        dey
        jmp     :-
:       getc    F_VAL
        tay
        lda     k
        sta     (ptr1),y
        iny
        tya
        putc    F_VAL
        jmp     @end
@notp:  lda     k
        cmp     #K_BKSP
        bne     @del
        getc    F_RO
        bne     @clear
        getc    F_VAL
        bne     @fx1
        jmp     @end
@fx1:
        sec
        sbc     #1
        putc    F_VAL
        jmp     @remove                 ; retire le caractere en val
@del:   cmp     #K_DEL
        bne     @left
        getc    F_RO
        bne     @clear
        getc    F_VAL
        cmp     t2
        bcs     @end
@remove:getc    F_VAL                   ; decale [val + 1, n] a gauche
        tay
:       iny
        lda     (ptr1),y
        dey
        sta     (ptr1),y
        iny
        cpy     t2
        bcc     :-
        jmp     @end
@clear: lda     #0
        tay
        sta     (ptr1),y
        putc    F_VAL
        jmp     @end
@left:  cmp     #K_LEFT
        bne     @right
        getc    F_RO
        bne     @end
        getc    F_VAL
        beq     @end
        sec
        sbc     #1
        putc    F_VAL
        jmp     @end
@right: cmp     #K_RIGHT
        bne     @home
        getc    F_RO
        bne     @end
        getc    F_VAL
        cmp     t2
        bcs     @end
        adc     #1
        putc    F_VAL
        jmp     @end
@home:  cmp     #K_HOME
        bne     @endk
        lda     #0
        putc    F_VAL
        jmp     @end
@endk:  cmp     #K_END
        bne     @no
        lda     t2
        putc    F_VAL
@end:   lda     #0                      ; le texte n'est plus selectionne
        putc    F_RO
        getc    F_TOP                   ; curseur visible
        sta     t
        getc    F_VAL
        cmp     t
        bcs     :+
        putc    F_TOP
        rts
:       sec
        sbc     t
        sta     t2
        getc    F_W
        sec
        sbc     #1
        cmp     t2
        bcs     :+
        getc    F_VAL
        sec
        ldy     #F_W
        sbc     (c_ptr),y
        clc
        adc     #1
        putc    F_TOP
:       rts
@no:    rts

; Touche A pour la liste c_ptr ; moved = 1 si le choix a change
list_key:
        sta     k
        lda     #0
        sta     moved
        jsr     lrows
        sec
        sbc     #1
        bne     :+
        lda     #1
:       sta     t2                      ; pas d'une page
        getc    F_RO
        beq     @sel
        ; lecture seule : on fait defiler
        getc    F_TOP
        ldx     k
        cpx     #K_UP
        bne     :+
        sec
        sbc     #1
        jmp     @settop
:       cpx     #K_DOWN
        bne     :+
        clc
        adc     #1
        jmp     @settop
:       cpx     #K_PGUP
        bne     :+
        sec
        sbc     t2
        jmp     @settop
:       cpx     #K_PGDN
        bne     :+
        clc
        adc     t2
        jmp     @settop
:       cpx     #K_HOME
        beq     @top0
        cpx     #K_CHOME
        beq     @top0
        cpx     #K_END
        beq     @topn
        cpx     #K_CEND
        beq     @topn
        rts
@top0:  lda     #0
        beq     @settop
@topn:  getc    F_N
@settop:putc    F_TOP
        jmp     lshow
@sel:   getc    F_N
        bne     :+
        rts
:       getc    F_VAL
        sta     t
        ldx     k
        cpx     #K_UP
        bne     :+
        sec
        sbc     #1
        jmp     @setv
:       cpx     #K_DOWN
        bne     :+
        clc
        adc     #1
        jmp     @setv
:       cpx     #K_PGUP
        bne     :+
        sec
        sbc     t2
        jmp     @setv
:       cpx     #K_PGDN
        bne     :+
        clc
        adc     t2
        jmp     @setv
:       cpx     #K_HOME
        beq     @v0
        cpx     #K_CHOME
        beq     @v0
        cpx     #K_END
        beq     @vn
        cpx     #K_CEND
        beq     @vn
        txa                             ; une lettre : element suivant qui
        jsr     printable               ; commence par elle
        bcs     :+
        rts
:       lda     k
        cmp     #' '
        bne     :+
        rts
:       jsr     toupper
        sta     k
        lda     t
        sta     tmp5
        getc    F_N
        sta     tmp6
@ll:    inc     tmp5
        lda     tmp5
        cmp     tmp6
        bcc     :+
        lda     #0
        sta     tmp5
:       getc    F_ITEM
        sta     ptr4
        iny
        lda     (c_ptr),y
        sta     ptr4+1
        lda     tmp5
        asl     a
        tay
        lda     (ptr4),y
        sta     ptr1
        iny
        lda     (ptr4),y
        sta     ptr1+1
        ldy     #0
        lda     (ptr1),y
        jsr     toupper
        cmp     k
        beq     @found
        lda     tmp5
        cmp     t
        bne     @ll
        rts
@found: lda     tmp5
        jmp     @setv
@v0:    lda     #0
        beq     @setv
@vn:    getc    F_N
        sec
        sbc     #1
@setv:  ; borne : <0 -> 0 (le pas peut faire passer sous zero), >= n -> n-1
        cmp     #$C0
        bcc     :+
        lda     #0
:       sta     tmp5
        getc    F_N
        sec
        sbc     #1
        cmp     tmp5
        bcs     :+
        sta     tmp5
:       lda     tmp5
        putc    F_VAL
        jsr     lshow
        getc    F_VAL
        cmp     t
        beq     :+
        lda     #1
        sta     moved
:       rts

; Boutons repartis sur la rangee qui suit le trait
place_buttons:
        lda     #0
        sta     t                       ; nombre
        sta     t2                      ; largeur totale
        ldx     #0
@cnt:   ldy     #D_NC
        txa
        cmp     (d_ptr),y
        bcs     @gap
        jsr     ctl_ptr
        getc    F_TYPE
        cmp     #DC_BTN
        bne     :+
        inc     t
        getc    F_TEXT
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     strlen
        clc
        adc     #4
        adc     t2
        sta     t2
:       inx
        bne     @cnt
@gap:   lda     t
        bne     :+
        rts
:       ldy     #D_W                    ; gap = (w - 2 - total) / (nb + 1)
        lda     (d_ptr),y
        sec
        sbc     #2
        sec
        sbc     t2
        sta     tmp1
        ldx     t
        inx
        stx     tmp2
        ldx     #0
        lda     tmp1
        bmi     @g1
:       cmp     tmp2
        bcc     :+
        sbc     tmp2
        inx
        bne     :-
:       txa
        bne     :+
@g1:    lda     #1
:       sta     tmp3                    ; gap
        clc
        adc     #1
        sta     tmp4                    ; colonne
        ldx     #0
@pl:    ldy     #D_NC
        txa
        cmp     (d_ptr),y
        bcs     @done
        jsr     ctl_ptr
        getc    F_TYPE
        cmp     #DC_BTN
        bne     @nx
        ldy     #D_SEP
        lda     (d_ptr),y
        clc
        adc     #1
        putc    F_ROW
        lda     tmp4
        putc    F_COL
        getc    F_TEXT
        sta     ptr1
        iny
        lda     (c_ptr),y
        sta     ptr1+1
        jsr     strlen
        clc
        adc     #4
        adc     tmp3
        adc     tmp4
        sta     tmp4
@nx:    inx
        bne     @pl
@done:  rts

; Bouton X actionne : C = 1 si la boite doit se fermer
press:  ldy     #D_CANCEL
        txa
        cmp     (d_ptr),y
        beq     @yes
        ldy     #D_HOOK+1
        lda     (d_ptr),y
        beq     @yes
        lda     #DE_ENTER
        jmp     call_hook
@yes:   sec
        rts

; Appelle le hook (A = evenement, X = element) en gardant d_ptr
call_hook:
        pha
        lda     d_ptr
        sta     d_sav
        lda     d_ptr+1
        sta     d_sav+1
        ldy     #D_HOOK
        lda     (d_ptr),y
        sta     ptr4
        iny
        lda     (d_ptr),y
        sta     ptr4+1
        pla
        jsr     @jmp
        php
        lda     d_sav
        sta     d_ptr
        lda     d_sav+1
        sta     d_ptr+1
        plp
        rts
@jmp:   jmp     (ptr4)

dlg_run:
        sta     d_ptr
        stx     d_ptr+1
        jsr     place_buttons
        ldy     #D_H
        lda     (d_ptr),y
        jsr     place_row
        sta     r0
        ldy     #D_W
        lda     #SCOLS
        sec
        sbc     (d_ptr),y
        lsr     a
        beq     :+
        sec
        sbc     #1
:       sta     c0
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        jsr     focusable
        bne     :+
        lda     #1
        jsr     next_focus
        jmp     @loop
:       jsr     set_focus

@loop:  jsr     scr_begin
        ldy     #D_H
        lda     (d_ptr),y
        sta     s_h
        ldy     #D_W
        lda     (d_ptr),y
        sta     s_n
        ldy     #D_TITLE
        lda     (d_ptr),y
        sta     ptr1
        iny
        lda     (d_ptr),y
        sta     ptr1+1
        ldy     #D_SEP
        lda     (d_ptr),y
        jsr     frame
        lda     r0
        clc
        adc     #1
        sta     cr
        lda     c0
        clc
        adc     #1
        sta     cc
        ldx     #0
@dl:    ldy     #D_NC
        txa
        cmp     (d_ptr),y
        bcs     @shad
        jsr     draw_ctl
        ldx     k
        inx
        bne     @dl
@shad:  lda     r0
        sta     s_row
        lda     c0
        sta     s_col
        ldy     #D_H
        lda     (d_ptr),y
        sta     s_h
        ldy     #D_W
        lda     (d_ptr),y
        sta     s_n
        jsr     scr_shadow
        lda     #<h_many
        ldx     #>h_many
        jsr     st_hint
        lda     cr
        ldx     cc
        jsr     scr_cursor

        jsr     kbd_wait
        beq     :+
        jmp     @loop                   ; C= seul : sans effet ici
:       jsr     kbd_get
        sta     b_key
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        jsr     ctl_ptr                 ; c_ptr : l'element actif
        lda     b_key
        cmp     #K_ESC
        bne     :+
        ldy     #D_CANCEL
        lda     (d_ptr),y
        rts
:       cmp     #K_TAB
        bne     :+
        lda     #1
        jsr     next_focus
        jmp     @loop
:       cmp     #K_STAB
        bne     :+
        lda     #$FF
        jsr     next_focus
        jmp     @loop
:       cmp     #K_ENTER
        bne     @type
        getc    F_TYPE
        cmp     #DC_BTN
        bne     @enter
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        jsr     press
        bcc     @back
        ldy     #D_FOCUS
        lda     (d_ptr),y
        rts
@enter: ldy     #D_HOOK+1               ; pas de hook : bouton par defaut
        lda     (d_ptr),y
        beq     @def
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        lda     #DE_ENTER
        jsr     call_hook
        bcc     @back
@def:   ldy     #D_DEF
        lda     (d_ptr),y
        rts
@back:  jmp     @loop
@type:  getc    F_TYPE
        cmp     #DC_EDIT
        bne     :+
        lda     b_key
        jsr     edit_key
        jmp     @loop
:       cmp     #DC_LIST
        bne     @chk
        lda     b_key
        jsr     list_key
        lda     moved
        beq     @back
        ldy     #D_HOOK+1
        lda     (d_ptr),y
        beq     @back
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        lda     #DE_MOVE
        jsr     call_hook
        jmp     @loop
@chk:   cmp     #DC_CHECK
        bne     @btn
        lda     b_key
        cmp     #' '
        bne     @arrows
        getc    F_VAL
        eor     #1
        putc    F_VAL
        jmp     @loop
@btn:   lda     b_key                   ; bouton
        cmp     #' '
        bne     @arrows
        ldy     #D_FOCUS
        lda     (d_ptr),y
        tax
        jsr     press
        bcc     @back
        ldy     #D_FOCUS
        lda     (d_ptr),y
        rts
@arrows:lda     b_key
        cmp     #K_UP
        beq     @prev
        cmp     #K_LEFT
        beq     @prev
        cmp     #K_DOWN
        beq     @next
        cmp     #K_RIGHT
        beq     @next
        jmp     @loop
@prev:  lda     #$FF
        jsr     next_focus
        jmp     @loop
@next:  lda     #1
        jsr     next_focus
        jmp     @loop

; ============================================================ textes
        .rodata
m_erreur: .byte "Erreur", 0
h_many:   .byte "RETURN=Executer STOP=Annuler <-=Suivant", 0
h_one:    .byte "RETURN=OK", 0
s_open:   .byte "< ", 0
s_close:  .byte " >", 0
s_unch:   .byte "[ ] ", 0
s_chk:    .byte "[X] ", 0
