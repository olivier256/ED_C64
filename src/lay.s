;
; lay.s - Decoupage du texte en rangees d'ecran, et dessin de la page
;
; Le texte est un flux d'octets PETSCII ; NL (RETURN) separe les
; paragraphes. Une rangee commence a une position s et s'arrete :
;   - apres un NL (fin de paragraphe) ;
;   - sinon, quand le caractere suivant ne tient plus dans LAYW colonnes :
;     on coupe juste apres le dernier espace de la rangee ; si ce
;     caractere est lui-meme un espace, il reste en bout de rangee ; s'il
;     n'y a aucun espace, on coupe net.
; La fin du texte se comporte comme un NL virtuel : la derniere rangee
; rend tlen + 1. Pas de tabulation (le PETSCII n'en a pas) : la colonne
; d'une position est sa distance au debut de la rangee.
;
; Le dessin ne refait que ce qui a change (voir render) : une frappe ne
; change que les rangees a partir de celle ou elle a lieu, jusqu'a celle
; ou le texte retombe sur ses pieds ; un deplacement du curseur n'en
; change aucune ; un defilement d'une rangee decale l'ecran et ne dessine
; qu'une rangee.

        .include "ed.inc"

        .export lay_row, row_start, rows_back, render, find_cursor
        .export lay_ins, lay_del, lay_reset, l_next, valid
        .export shown_lo, shown_hi, crow, ccol, sel_a, sel_b, sel_on
        .import p2a, buf_rfind_nl, p2s, rowlo, rowhi, TXT_START

WIN     = 39                            ; fenetre : de quoi remplir une rangee

        .bss
rowbuf:  .res   WIN                     ; fenetre recopiee (trou au milieu)
l_ateot: .res   1                       ; la rangee finit avec le texte
l_nl:    .res   1                       ; la rangee finit par un NL
l_next:  .res   2                       ; debut de la rangee suivante
shown_lo:.res   TROWS + 1               ; debut des rangees affichees
shown_hi:.res   TROWS + 1
crow:    .res   1                       ; curseur a l'ecran (rangee de texte)
ccol:    .res   1
sel_on:  .res   1                       ; selection a dessiner [sel_a, sel_b)
sel_a:   .res   2
sel_b:   .res   2
osel_on: .res   1                       ; selection affichee
osel_a:  .res   2
osel_b:  .res   2
otop:    .res   2                       ; top de la page affichee
valid:   .res   1                       ; la page affichee est a jour
e_on:    .res   1                       ; modifications depuis le dernier dessin
e_lo:    .res   2                       ; ...a partir de cette position
e_hi:    .res   2                       ; ...jusqu'a celle-ci (nouvelles positions)
e_dl:    .res   2                       ; decalage du texte apres e_hi
ring_lo: .res   TROWS
ring_hi: .res   TROWS
r_from:  .res   1
r_to:    .res   1
r_i:     .res   1
r_need:  .res   1
r_ri:    .res   1
tmpw:    .res   2
tmpw2:   .res   2
l_rem:   .res   2
l_lim:   .res   1
oshown_lo:.res  TROWS + 1               ; la page avant la modification
oshown_hi:.res  TROWS + 1
ds_end:  .res   2

        .code

; ============================================================ lay_row
; Entree : l_start (position), l_draw (0 ou 1), l_scr (adresse ecran de
; la rangee, colonne TCOL0, si on dessine). Sortie : l_e (caracteres
; consommes), l_fill (dessines), l_nl, l_ateot, l_next et A/X = debut
; de la rangee suivante.
lay_row:
        ; ---- fenetre : l_n caracteres a partir de l_start, en l_src
        lda     #$FF
        sta     l_split
        lda     #0
        sta     l_eot
        sec                             ; reste = tlen - l_start
        lda     tlen
        sbc     l_start
        sta     l_rem
        lda     tlen+1
        sbc     l_start+1
        sta     l_rem+1
        bne     @big
        lda     l_rem
        cmp     #WIN
        bcs     @big
        sta     l_n
        lda     #1
        sta     l_eot
        bne     :+
@big:   lda     #WIN
        sta     l_n
:       lda     l_start
        ldx     l_start+1
        jsr     p2a
        sta     l_src
        stx     l_src+1
        ; le trou est-il dans la fenetre ? (l_start < g0off et
        ; g0off - l_start < l_n)
        cmp16   l_start, g0off
        bcs     @direct
        sec
        lda     g0off
        sbc     l_start
        tax
        lda     g0off+1
        sbc     l_start+1
        bne     @direct
        cpx     l_n
        bcs     @direct
        ; recopie : x octets avant le trou, puis la suite apres g1
        stx     l_split
        ldy     #0
        cpx     #0
        beq     @c2
@c1:    lda     (l_src),y
        sta     rowbuf,y
        iny
        dex
        bne     @c1
@c2:    lda     g1
        sec
        sbc     l_split
        sta     ptr4
        lda     g1+1
        sbc     #0
        sta     ptr4+1
@c3:    cpy     l_n
        bcs     @c4
        lda     (ptr4),y
        sta     rowbuf,y
        iny
        bne     @c3
@c4:    lda     #<rowbuf
        sta     l_src
        lda     #>rowbuf
        sta     l_src+1
@direct:
        ; ---- parcours, jusqu'a l_lim = min(l_n, LAYW) caracteres
        lda     #0
        sta     l_last
        sta     l_nl
        sta     l_ateot
        lda     l_n
        cmp     #LAYW
        bcc     :+
        lda     #LAYW
:       sta     l_lim
        ldy     #0
        cpy     l_lim
        bcs     @lim
        lda     l_draw
        bne     @dlp
@lp:    lda     (l_src),y               ; sans dessin
        cmp     #NL
        beq     @nl
        iny
        cmp     #' '
        beq     @sp
@ck:    cpy     l_lim
        bcc     @lp
        bcs     @lim
@sp:    sty     l_last
        jmp     @ck
@dlp:   lda     (l_src),y               ; avec dessin : 33 cycles par caractere
        tax
        cpx     #NL
        beq     @nl
        lda     p2s,x
        sta     (l_scr),y
        iny
        cmp     #$20                    ; l'espace (seul code d'ecran $20)
        beq     @dsp
@dck:   cpy     l_lim
        bcc     @dlp
        bcs     @lim
@dsp:   sty     l_last
        jmp     @dck
@lim:   cpy     l_n                     ; fin du texte, ou rangee pleine
        beq     @eot
        lda     (l_src),y
        cmp     #NL
        beq     @nl
        jmp     @full
@eot:   sty     l_e
        sty     l_fill
        lda     #1
        sta     l_ateot
        bne     @end
@nl:    sty     l_fill
        iny
        sty     l_e
        lda     #1
        sta     l_nl
        bne     @end
@full:  cmp     #' '                    ; ne tient plus
        bne     :+
        sty     l_fill                  ; l'espace reste en bout de rangee
        iny
        sty     l_e
        bne     @end
:       lda     l_last
        beq     :+
        sta     l_e                     ; apres le dernier espace
        sta     l_fill
        bne     @end
:       sty     l_e                     ; mot plus long que la rangee
        sty     l_fill
@end:   ; ---- fin de la rangee a blanc, puis la selection
        lda     l_draw
        beq     @next
        ldy     l_fill
        lda     #$20
@blank: cpy     #TCOLS
        bcs     :+
        sta     (l_scr),y
        iny
        bne     @blank
:       lda     sel_on
        beq     @next
        jsr     draw_sel
@next:  lda     l_ateot
        beq     :+
        lda     tlen                    ; fin du texte : tlen + 1
        ldx     tlen+1
        clc
        adc     #1
        bcc     @ret
        inx
        bcs     @ret
:       lda     l_e
        clc
        adc     l_start
        tax
        lda     l_start+1
        adc     #0
        pha
        txa
        tay
        pla
        tax
        tya
@ret:   sta     l_next
        stx     l_next+1
        rts

; Inverse les caracteres de la rangee qui sont dans la selection :
; de max(sel_a, l_start) a min(sel_b, l_start + l_fill + l_nl)
draw_sel:
        ; fin de la rangee (position) dans ds_end
        lda     l_fill
        clc
        adc     l_nl
        clc
        adc     l_start
        sta     ds_end
        lda     l_start+1
        adc     #0
        sta     ds_end+1
        cmp16   sel_a, ds_end            ; selection apres la rangee
        bcs     @done
        cmp16   l_start, sel_b          ; ...ou avant
        bcs     @done
        ; debut dans la rangee
        ldy     #0
        cmp16   sel_a, l_start
        bcc     :+
        lda     sel_a
        sec
        sbc     l_start
        tay
:       sty     tmp1
        ; fin dans la rangee
        cmp16   sel_b, ds_end
        bcc     :+
        lda     ds_end
        sec
        sbc     l_start
        jmp     @to
:       lda     sel_b
        sec
        sbc     l_start
@to:    sta     tmp2
        ldy     tmp1
@lp:    cpy     tmp2
        bcs     @done
        lda     (l_scr),y
        ora     #$80
        sta     (l_scr),y
        iny
        bne     @lp
@done:  rts

; ============================================================ row_start
; A/X : position -> A/X : debut de la rangee qui la contient
row_start:
        sta     tmpw
        stx     tmpw+1
        jsr     buf_rfind_nl            ; debut du paragraphe
        bcc     :+
        lda     #$FF
        tax
:       clc
        adc     #1
        bcc     :+
        inx
:       sta     l_start
        stx     l_start+1
        lda     #0
        sta     l_draw
@lp:    jsr     lay_row
        cmp16   tmpw, l_next            ; tmpw < next : c'est cette rangee
        bcc     @done
        mov16   l_start, l_next
        jmp     @lp
@done:  lda     l_start
        ldx     l_start+1
        rts

; ============================================================ rows_back
; A/X : debut d'une rangee, Y : n -> A/X : debut de la rangee n rangees
; plus haut (ou 0). On remonte paragraphe par paragraphe ; chacun est
; decoupe une seule fois, en gardant les debuts de ses dernieres rangees
; dans un anneau.
rows_back:
        sta     tmpw
        stx     tmpw+1
        sty     r_need
        lda     #0
        sta     l_draw
@para:  lda     r_need
        bne     :+
        jmp     @done
:       lda     tmpw
        ora     tmpw+1
        bne     :+
        jmp     @done
:
        ld16    tmpw                    ; debut du paragraphe de tmpw - 1
        sec
        sbc     #1
        bcs     :+
        dex
:       jsr     buf_rfind_nl
        bcc     :+
        lda     #$FF
        tax
:       clc
        adc     #1
        bcc     :+
        inx
:       st16    l_start
        st16    tmpw2                   ; garde le debut du paragraphe
        lda     #0
        sta     r_ri                    ; prochaine case de l'anneau
        sta     r_i                     ; rangees trouvees (au plus 255 comptees)
@row:   cmp16   l_start, tmpw
        bcs     @end
        ldy     r_ri
        lda     l_start
        sta     ring_lo,y
        lda     l_start+1
        sta     ring_hi,y
        iny
        cpy     #TROWS
        bcc     :+
        ldy     #0
:       sty     r_ri
        lda     r_i
        cmp     #$FF
        beq     :+
        inc     r_i
:       jsr     lay_row
        mov16   l_start, l_next
        jmp     @row
@end:   lda     r_i                     ; assez de rangees dans ce paragraphe ?
        cmp     r_need
        bcc     @more
        lda     r_ri                    ; case = r_ri - need (modulo TROWS)
        sec
        sbc     r_need
        bcs     :+
        adc     #TROWS
:       tay
        lda     ring_lo,y
        ldx     ring_hi,y
        rts
@more:  lda     r_need
        sec
        sbc     r_i
        sta     r_need
        mov16   tmpw, tmpw2
        jmp     @para
@done:  ld16    tmpw
        rts

; ============================================================ suivi
; Le texte va changer : w2 octets inseres (lay_ins) ou supprimes (lay_del)
; en w1. render() ne redessinera que ce qu'il faut.
lay_reset:
        lda     #0
        sta     valid
        sta     e_on
        sta     osel_on
        rts

lay_ins:
        lda     e_on
        bne     @more
        mov16   e_lo, w1                ; premiere : [w1, w1 + w2)
        mov16   e_hi, w1
        add16   e_hi, w2
        mov16   e_dl, w2
        inc     e_on
        rts
@more:  cmp16   w1, e_lo
        bcs     :+
        mov16   e_lo, w1
:       cmp16   e_hi, w1                ; e_hi apres w1 : decale
        bcc     :+
        add16   e_hi, w2
:       mov16   tmpw, w1                ; e_hi >= w1 + w2
        add16   tmpw, w2
        cmp16   e_hi, tmpw
        bcs     :+
        mov16   e_hi, tmpw
:       add16   e_dl, w2
        rts

lay_del:
        lda     e_on
        bne     @more
        mov16   e_lo, w1
        mov16   e_hi, w1
        lda     #0
        sec
        sbc     w2
        sta     e_dl
        lda     #0
        sbc     w2+1
        sta     e_dl+1
        inc     e_on
        rts
@more:  cmp16   w1, e_lo
        bcs     :+
        mov16   e_lo, w1
:       mov16   tmpw, w1                ; e_hi > w1 + w2 : e_hi -= w2
        add16   tmpw, w2
        cmp16   tmpw, e_hi
        bcs     :+
        sub16   e_hi, w2
        jmp     @dl
:       cmp16   w1, e_hi                ; w1 < e_hi <= w1 + w2 : e_hi = w1
        bcs     @dl
        mov16   e_hi, w1
@dl:    sub16   e_dl, w2
        rts

; ============================================================ render
; Dessine les rangees de texte de la page qui commence a top. A : 1 pour
; tout redessiner (apres une boite ou un menu).
render:
        sta     tmp5
        ; la selection a-t-elle change ?
        lda     sel_on
        cmp     osel_on
        bne     @selchg
        lda     sel_on
        beq     @nosel
        lda     sel_a
        cmp     osel_a
        bne     @selchg
        lda     sel_a+1
        cmp     osel_a+1
        bne     @selchg
        lda     sel_b
        cmp     osel_b
        bne     @selchg
        lda     sel_b+1
        cmp     osel_b+1
        bne     @selchg
@nosel: lda     #0
        beq     :+
@selchg:lda     #1
:       sta     tmp6                    ; tmp6 : la selection a change

        lda     tmp5
        bne     @all
        lda     valid
        beq     @all
        lda     top                     ; top a change ?
        cmp     otop
        bne     @top
        lda     top+1
        cmp     otop+1
        bne     @top
        lda     e_on
        bne     @edit
        lda     tmp6
        bne     @sel
        rts                             ; rien a faire
@top:   lda     e_on                    ; defilement d'une rangee ?
        ora     tmp6
        bne     @all
        lda     top
        cmp     shown_lo+1
        bne     :+
        lda     top+1
        cmp     shown_hi+1
        bne     :+
        jmp     scroll_up
:       jsr     try_scroll_down
        bcc     @done
@all:   lda     #0
        jmp     draw_from
@edit:  lda     tmp6
        bne     @all
        ; premiere rangee a refaire : celle qui contient e_lo, moins une
        lda     e_lo                    ; (positions anciennes)
        cmp     shown_lo+TROWS
        lda     e_lo+1
        sbc     shown_hi+TROWS
        bcs     @skip                   ; apres la page : rien de visible
        ldx     #TROWS - 1
@find:  lda     e_lo
        cmp     shown_lo,x
        lda     e_lo+1
        sbc     shown_hi,x
        bcs     :+
        dex
        bne     @find
:       txa
        beq     :+
        dex
:       txa
        jmp     draw_from
@skip:  lda     #0                      ; (les debuts de la page sont
        sta     e_on                    ; tous avant la modification)
@done:  rts
@sel:   jmp     draw_sel_rows

; Refait les rangees de A a la fin de la page
draw_from:
        sta     r_from
        ldx     #TROWS                  ; garde la page d'avant
:       lda     shown_lo,x
        sta     oshown_lo,x
        lda     shown_hi,x
        sta     oshown_hi,x
        dex
        bpl     :-
        ldx     r_from
        bne     :+
        mov16   l_start, top
        jmp     @go
:       lda     shown_lo,x
        sta     l_start
        lda     shown_hi,x
        sta     l_start+1
@go:    lda     r_from
        sta     r_i
@row:   ldx     r_i
        cpx     #TROWS
        bcc     :+
        jmp     @end
:       ; apres la modification, le texte retombe-t-il sur une ancienne
        ; rangee (decalee de e_dl) ? La meme : on s'arrete. Celle d'avant
        ; (une rangee de plus) ou celle d'apres (une de moins) : on decale
        ; l'ecran au lieu de tout redessiner.
        cpx     r_from
        beq     @draw
        lda     e_on
        beq     @draw
        lda     valid
        beq     @draw
        cmp16   l_start, e_hi
        bcc     @draw
        ldx     r_i
        jsr     same_old                ; ancienne rangee x ?
        bne     :+
        jmp     @same
:       ldx     r_i
        dex
        jsr     same_old                ; ancienne rangee x - 1 ?
        bne     :+
        jmp     @down
:       ldx     r_i
        cpx     #TROWS - 1
        bcs     @draw
        inx
        jsr     same_old                ; ancienne rangee x + 1 ?
        bne     @draw
        jmp     @up
@draw:  ldx     r_i
        jsr     draw_row_x
@nx:    inc     r_i
        jmp     @row
@end:   lda     l_start
        sta     shown_lo+TROWS
        lda     l_start+1
        sta     shown_hi+TROWS
@fin:   lda     #1
        sta     valid
        lda     #0
        sta     e_on
        mov16   otop, top
        jmp     save_sel

@same:  ldx     r_i                     ; la suite ne bouge que de e_dl
:       jsr     old_shifted
        inx
        cpx     #TROWS + 1
        bcc     :-
        jmp     @fin

@down:  ; une rangee de plus : les anciennes x..19 descendent en x+1..20
        ldx     #TROWS - 1
:       cpx     r_i
        beq     :+
        bcc     :+
        txa
        tay                             ; destination y = x
        dex                             ; source x - 1
        jsr     copy_row
        jmp     :-
:       ldx     r_i                     ; debuts : shown[j] = ancien[j-1] + dl
        inx
:       dex
        jsr     old_shifted_to_next
        inx
        inx
        cpx     #TROWS + 1
        bcc     :-
        ldx     r_i                     ; et la rangee x elle-meme
        jsr     draw_row_x
        jmp     @fin

@up:    ; une rangee de moins : les anciennes x+1..20 montent en x..19
        ldx     r_i
:       cpx     #TROWS - 1
        bcs     :+
        txa
        tay                             ; destination x
        inx                             ; source x + 1
        jsr     copy_row
        jmp     :-
:       ldx     r_i                     ; debuts : shown[j] = ancien[j+1] + dl
:       inx
        jsr     old_shifted_to_prev
        cpx     #TROWS
        bcc     :-
        ldx     #TROWS - 1              ; la derniere est nouvelle
        lda     shown_lo,x
        sta     l_start
        lda     shown_hi,x
        sta     l_start+1
        jsr     draw_row_x
        lda     l_start                 ; (draw_row_x a avance l_start)
        sta     shown_lo+TROWS
        lda     l_start+1
        sta     shown_hi+TROWS
        jmp     @fin

; Z = 1 si l_start = ancienne rangee x + e_dl
same_old:
        lda     oshown_lo,x
        clc
        adc     e_dl
        sta     tmpw
        lda     oshown_hi,x
        adc     e_dl+1
        cmp     l_start+1
        bne     :+
        lda     tmpw
        cmp     l_start
:       rts

; shown[x] = ancienne[x] + e_dl
old_shifted:
        clc
        lda     oshown_lo,x
        adc     e_dl
        sta     shown_lo,x
        lda     oshown_hi,x
        adc     e_dl+1
        sta     shown_hi,x
        rts

; shown[x + 1] = ancienne[x] + e_dl
old_shifted_to_next:
        clc
        lda     oshown_lo,x
        adc     e_dl
        sta     shown_lo+1,x
        lda     oshown_hi,x
        adc     e_dl+1
        sta     shown_hi+1,x
        rts

; shown[x - 1] = ancienne[x] + e_dl
old_shifted_to_prev:
        clc
        lda     oshown_lo,x
        adc     e_dl
        sta     shown_lo-1,x
        lda     oshown_hi,x
        adc     e_dl+1
        sta     shown_hi-1,x
        rts

; Copie la rangee de texte x de l'ecran sur la rangee y (X garde)
copy_row:
        stx     tmp1
        lda     rowlo+TROW0,x
        clc
        adc     #TCOL0
        sta     ptr1
        lda     rowhi+TROW0,x
        adc     #0
        sta     ptr1+1
        lda     rowlo+TROW0,y
        clc
        adc     #TCOL0
        sta     ptr2
        lda     rowhi+TROW0,y
        adc     #0
        sta     ptr2+1
        ldy     #TCOLS - 1
:       lda     (ptr1),y
        sta     (ptr2),y
        dey
        bpl     :-
        ldx     tmp1
        rts

; Dessine la rangee de texte x a partir de l_start ; shown[x] = l_start,
; puis l_start = debut de la suivante
draw_row_x:
        lda     l_start
        sta     shown_lo,x
        lda     l_start+1
        sta     shown_hi,x
        lda     rowlo+TROW0,x           ; ou dessiner
        clc
        adc     #TCOL0
        sta     l_scr
        lda     rowhi+TROW0,x
        adc     #0
        sta     l_scr+1
        cmp16   tlen, l_start           ; au-dela du texte : rangee vide
        bcs     :+
        ldy     #TCOLS - 1
        lda     #$20
@clr:   sta     (l_scr),y
        dey
        bpl     @clr
        rts
:       lda     #1
        sta     l_draw
        jsr     lay_row
        mov16   l_start, l_next
        rts

save_sel:
        lda     sel_on
        sta     osel_on
        mov16   osel_a, sel_a
        mov16   osel_b, sel_b
        rts

; La selection a change, pas le texte : on ne refait que les rangees qui
; touchent la partie changee (entre les anciennes et les nouvelles bornes)
draw_sel_rows:
        ; tmpw = debut, tmpw2 = fin de la partie changee
        lda     osel_on
        bne     :+
        mov16   tmpw, sel_a             ; pas d'ancienne : la nouvelle
        mov16   tmpw2, sel_b
        jmp     @rows
:       lda     sel_on
        bne     :+
        mov16   tmpw, osel_a            ; plus de nouvelle : l'ancienne
        mov16   tmpw2, osel_b
        jmp     @rows
:       mov16   tmpw, sel_a             ; les deux : du plus petit debut
        cmp16   osel_a, sel_a           ; different a la plus grande fin
        bcs     :+
        mov16   tmpw, osel_a
:       lda     sel_a
        cmp     osel_a
        bne     :+
        lda     sel_a+1
        cmp     osel_a+1
        bne     :+
        mov16   tmpw, sel_b             ; meme debut : seule la fin change
        cmp16   osel_b, sel_b
        bcs     :+
        mov16   tmpw, osel_b
:       mov16   tmpw2, sel_b
        cmp16   sel_b, osel_b
        bcs     :+
        mov16   tmpw2, osel_b
:       lda     sel_b
        cmp     osel_b
        bne     @rows
        lda     sel_b+1
        cmp     osel_b+1
        bne     @rows
        mov16   tmpw2, sel_a            ; meme fin : seul le debut change
        cmp16   sel_a, osel_a
        bcs     @rows
        mov16   tmpw2, osel_a
@rows:  ; rangees i dont [shown[i], shown[i+1]) touche [tmpw, tmpw2]
        ldx     #0
@lp:    cpx     #TROWS
        bcs     @done
        lda     tmpw2                   ; shown[i] > tmpw2 : fini
        cmp     shown_lo,x
        lda     tmpw2+1
        sbc     shown_hi,x
        bcc     @done
        lda     shown_lo+1,x            ; shown[i+1] <= tmpw : pas encore
        cmp     tmpw
        lda     shown_hi+1,x
        sbc     tmpw+1
        bcc     @nx
        beq     :+
        jmp     @do
:       lda     shown_lo+1,x
        cmp     tmpw
        beq     @nx
@do:    lda     shown_lo,x              ; rangee de texte : on la refait
        sta     l_start
        lda     shown_hi,x
        sta     l_start+1
        cmp16   tlen, l_start
        bcc     @nx
        stx     r_i
        lda     rowlo+TROW0,x
        clc
        adc     #TCOL0
        sta     l_scr
        lda     rowhi+TROW0,x
        adc     #0
        sta     l_scr+1
        lda     #1
        sta     l_draw
        jsr     lay_row
        ldx     r_i
@nx:    inx
        bne     @lp
@done:  jmp     save_sel

; top est la rangee qui suivait la premiere : on remonte l'ecran d'une
; rangee et on dessine la derniere
scroll_up:
        ldx     #0                      ; rangees 1..20 -> 0..19
@row:   lda     rowlo+TROW0,x
        clc
        adc     #TCOL0
        sta     ptr1
        lda     rowhi+TROW0,x
        adc     #0
        sta     ptr1+1
        lda     ptr1
        clc
        adc     #SCOLS
        sta     ptr2
        lda     ptr1+1
        adc     #0
        sta     ptr2+1
        ldy     #TCOLS - 1
@cp:    lda     (ptr2),y
        sta     (ptr1),y
        dey
        bpl     @cp
        lda     shown_lo+1,x
        sta     shown_lo,x
        lda     shown_hi+1,x
        sta     shown_hi,x
        inx
        cpx     #TROWS - 1
        bcc     @row
        lda     shown_lo+TROWS          ; la derniere rangee
        sta     shown_lo+TROWS-1
        lda     shown_hi+TROWS
        sta     shown_hi+TROWS-1
        lda     #TROWS - 1
        jmp     draw_from

; top est la rangee qui precede la premiere ? Si oui, on descend
; l'ecran d'une rangee, on dessine la premiere, C = 0 ; sinon C = 1.
try_scroll_down:
        lda     top                     ; top doit etre avant
        cmp     shown_lo
        lda     top+1
        sbc     shown_hi
        bcs     @no
        mov16   l_start, top
        lda     #0
        sta     l_draw
        jsr     lay_row
        lda     l_next
        cmp     shown_lo
        bne     @no
        lda     l_next+1
        cmp     shown_hi
        bne     @no
        lda     shown_lo+TROWS-1        ; la derniere sort : elle devient
        sta     shown_lo+TROWS          ; la suivante de la page
        lda     shown_hi+TROWS-1
        sta     shown_hi+TROWS
        ldx     #TROWS - 1              ; rangees 19..0 -> 20..1
@row:   lda     rowlo+TROW0-1,x
        clc
        adc     #TCOL0
        sta     ptr1
        lda     rowhi+TROW0-1,x
        adc     #0
        sta     ptr1+1
        lda     ptr1
        clc
        adc     #SCOLS
        sta     ptr2
        lda     ptr1+1
        adc     #0
        sta     ptr2+1
        ldy     #TCOLS - 1
@cp:    lda     (ptr1),y
        sta     (ptr2),y
        dey
        bpl     @cp
        lda     shown_lo-1,x
        sta     shown_lo,x
        lda     shown_hi-1,x
        sta     shown_hi,x
        dex
        bne     @row
        lda     #0
        jsr     draw_one
        clc
        rts
@no:    sec
        rts

; Dessine la seule rangee 0 (top), sans toucher aux autres
draw_one:
        mov16   l_start, top
        lda     top
        sta     shown_lo
        lda     top+1
        sta     shown_hi
        lda     rowlo+TROW0
        clc
        adc     #TCOL0
        sta     l_scr
        lda     rowhi+TROW0
        adc     #0
        sta     l_scr+1
        lda     #1
        sta     l_draw
        jsr     lay_row
        jmp     @fin
@fin:   lda     #1
        sta     valid
        mov16   otop, top
        rts

; ============================================================ find_cursor
; crow, ccol : place du curseur dans la page affichee ; C = 1 s'il n'y
; est pas, ou si la page affichee n'est plus a jour (texte modifie depuis)
find_cursor:
        lda     valid
        beq     @no
        lda     e_on
        bne     @no
        ldx     #0
@lp:    lda     cur                     ; shown[i] <= cur ?
        cmp     shown_lo,x
        lda     cur+1
        sbc     shown_hi,x
        bcc     @no
        lda     cur                     ; cur < shown[i+1] ?
        cmp     shown_lo+1,x
        lda     cur+1
        sbc     shown_hi+1,x
        bcc     @yes
        inx
        cpx     #TROWS
        bcc     @lp
@no:    sec
        rts
@yes:   stx     crow
        lda     cur
        sec
        sbc     shown_lo,x
        sta     ccol
        clc
        rts
