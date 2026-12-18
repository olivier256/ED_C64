;
; cmd.s - Commandes a boites : fichiers, recherche, aide
;
; Ouvrir, Enregistrer (sous), confirmation des modifications perdues,
; Chercher, Suivant, Remplacer, Clavier et A propos. Tout passe par les
; boites de dlg.s et les fichiers de fio.s / fdl.s ; l'ecran est
; recompose (render_all) des qu'une boite se ferme.

        .include "ed.inc"

        .export do_open, do_save_cmd, do_find, do_replace, keys_box
        .export about_box, confirm_discard, findstr
        .import dlg_box, dlg_run, dlg_avoid, ctl_ptr, m_erreur
        .import db_title, db_text, db_btns, db_n, db_def, db_esc
        .importzp D_TITLE, D_H, D_W, D_SEP, D_CTL, D_NC, D_FOCUS, D_DEF
        .importzp D_CANCEL, D_HOOK
        .importzp F_TYPE, F_ROW, F_COL, F_W, F_H, F_TEXT, F_BUF, F_MAX
        .importzp F_VAL, F_TOP, F_N, F_ITEM, F_RO
        .importzp DC_TEXT, DC_EDIT, DC_CHECK, DC_LIST, DC_BTN
        .importzp FIO_OK, FIO_NOFILE, FIO_NOMEM, FIO_ERR, FIO_VERIFY
        .import fio_load, fio_save, fio_exists, fio_msg
        .import fdl_open, fdl_saveas, fd_out
        .import say, render_all, del_range, ins_raw, new_doc, fname, dirty
        .import has_sel, sel_ab, sa, sb, select_at, isword, msg, msg_gen
        .import u_begin, u_forget, u_fail, u_have, hist_yield, tw, tw2
        .import buf_at, st_set, res_used, crow
        .import TXT_START, p2a

        .bss
findstr: .res   32
repstr:  .res   32
f_case:  .res   1                       ; majuscules/minuscules distinctes
f_word:  .res   1                       ; mot entier
flen:    .res   1
f0:      .res   1                       ; premiere lettre, et son autre
f1:      .res   1                       ; casse
sp:      .res   2                       ; recherche : position de depart
lim:     .res   2                       ; derniere position possible + 1
seg:     .res   2                       ; fin du morceau balaye
a0:      .res   2                       ; son adresse de depart
t:       .res   160                     ; texte des boites
tq:      .res   1                       ; sa longueur
oldn:    .res   NAMELEN
newn:    .res   NAMELEN
fctl:    .res   9 * 16
fdlg:    .res   13
ic:      .res   1
r_ret:   .res   1
cnt:     .res   2                       ; remplacements
stop:    .res   1
ra:      .res   2                       ; remplacement : [ra, rb)
rb:      .res   2
rr:      .res   2
last:    .res   2
start:   .res   2
ask:     .res   1
rl:      .res   1
nd:      .res   6
        .segment "HICODE"
; ============================================================ outils
; t = "" puis t += chaine A/X ; tnum : t += entier A/X en decimal
tclr:   lda     #0
        sta     tq
        sta     t
        rts
tcat:   sta     ptr2
        stx     ptr2+1
        ldy     #0
        ldx     tq
:       lda     (ptr2),y
        sta     t,x
        beq     :+
        inx
        iny
        bne     :-
:       stx     tq
        rts
tnum:   sta     w1
        stx     w1+1
        ldy     #0
@div:   lda     #0                      ; w1 / 10 -> w1, reste dans A
        ldx     #16
@bit:   asl     w1
        rol     w1+1
        rol     a
        cmp     #10
        bcc     :+
        sbc     #10
        inc     w1
:       dex
        bne     @bit
        ora     #'0'
        sta     nd,y
        iny
        lda     w1
        ora     w1+1
        bne     @div
        ldx     tq
:       dey
        lda     nd,y
        sta     t,x
        inx
        tya
        bne     :-
        lda     #0
        sta     t,x
        stx     tq
        rts

; Boite a boutons : titre A/X, texte t, boutons ptr1 (table), Y = nombre,
; db_def / db_esc deja mis ; rend A
box:    sta     db_title
        stx     db_title+1
        sty     db_n
        lda     ptr1
        sta     db_btns
        lda     ptr1+1
        sta     db_btns+1
        lda     #<t
        sta     db_text
        lda     #>t
        sta     db_text+1
        jsr     dlg_box
        pha
        jsr     render_all
        pla
        rts

; Boite d'erreur, texte t
err_box:lda     #<b_ok
        sta     ptr1
        lda     #>b_ok
        sta     ptr1+1
        lda     #0
        sta     db_def
        sta     db_esc
        lda     #<m_erreur
        ldx     #>m_erreur
        ldy     #1
        jmp     box

; t += les 30 premiers caracteres du message du lecteur
tdrive: ldx     tq
        ldy     #0
:       lda     fio_msg,y
        sta     t,x
        beq     :+
        inx
        iny
        cpy     #30
        bcc     :-
        lda     #0
        sta     t,x
:       stx     tq
        rts

; Copie de noms (NAMELEN) : X/Y = source, ptr2 = destination
ncopy:  stx     ptr1
        sty     ptr1+1
        ldy     #0
:       lda     (ptr1),y
        sta     (ptr2),y
        beq     :+
        iny
        cpy     #NAMELEN
        bcc     :-
:       rts
.macro  namecpy dst, src
        lda     #<dst
        sta     ptr2
        lda     #>dst
        sta     ptr2+1
        ldx     #<src
        ldy     #>src
        jsr     ncopy
.endmacro

; Z = 1 si les noms ptr1 et fname sont egaux
same_fname:
        ldy     #0
:       lda     (ptr1),y
        cmp     fname,y
        bne     :+
        cmp     #0
        beq     :+
        iny
        bne     :-
:       rts

; ============================================================ a propos
about_box:
        jsr     tclr
        lda     #<m_about
        ldx     #>m_about
        jsr     tcat
        lda     tlen
        ldx     tlen+1
        jsr     tnum
        lda     #'/'
        jsr     tch
        lda     #<(TXT_END - TXT_START)
        ldx     #>(TXT_END - TXT_START)
        jsr     tnum
        lda     #<m_oct
        ldx     #>m_oct
        jsr     tcat
        lda     #<m_res
        ldx     #>m_res
        jsr     tcat
        jsr     res_used
        jsr     tnum
        lda     #'/'
        jsr     tch
        lda     #<(RES_END - RES_BEG)
        ldx     #>(RES_END - RES_BEG)
        jsr     tnum
        lda     #<m_oct
        ldx     #>m_oct
        jsr     tcat
        lda     #<b_ok
        sta     ptr1
        lda     #>b_ok
        sta     ptr1+1
        lda     #0
        sta     db_def
        sta     db_esc
        lda     #<m_tabout
        ldx     #>m_tabout
        ldy     #1
        jmp     box

tch:    ldx     tq
        sta     t,x
        inx
        lda     #0
        sta     t,x
        stx     tq
        rts

; ============================================================ fichiers
; Le fichier newn existe deja (et ce n'est pas le document) : le
; remplacer ? C = 1 : non
confirm_overwrite:
        lda     #<newn
        sta     ptr1
        lda     #>newn
        sta     ptr1+1
        jsr     same_fname
        beq     @yes
        lda     #<newn
        sta     ptr1
        lda     #>newn
        sta     ptr1+1
        jsr     fio_exists
        bcs     @yes
        jsr     tclr
        lda     #<newn
        ldx     #>newn
        jsr     tcat
        lda     #<m_exists
        ldx     #>m_exists
        jsr     tcat
        lda     #<b_yesno
        sta     ptr1
        lda     #>b_yesno
        sta     ptr1+1
        lda     #1
        sta     db_def
        sta     db_esc
        lda     #<m_tsaveas
        ldx     #>m_tsaveas
        ldy     #2
        jsr     box
        cmp     #0
        beq     @yes
        sec
        rts
@yes:   clc
        rts

; Enregistrer (A = 1 : sous un autre nom) ; C = 1 si rien n'a ete
; enregistre
do_save_cmd:
        sta     tmp1
        namecpy oldn, fname
        lda     tmp1
        bne     @ask
        lda     fname
        bne     @save
@ask:   lda     #<fname
        sta     ptr1
        lda     #>fname
        sta     ptr1+1
        jsr     fdl_saveas
        php
        jsr     render_all
        plp
        bcc     :+
        rts                             ; Annuler (C = 1)
:       namecpy newn, fd_out
        jsr     confirm_overwrite
        bcc     :+
        rts
:       namecpy fname, newn
@save:  lda     #<m_saving
        ldx     #>m_saving
        ldy     #0
        jsr     say
        jsr     render_all
        lda     #<fname
        sta     ptr1
        lda     #>fname
        sta     ptr1+1
        jsr     fio_save
        cmp     #FIO_OK
        beq     @ok
        pha
        namecpy fname, oldn
        jsr     tclr
        pla
        cmp     #FIO_VERIFY
        bne     :+
        lda     #<m_verif
        ldx     #>m_verif
        jsr     tcat
        jmp     @err
:       lda     #<m_notsaved
        ldx     #>m_notsaved
        jsr     tcat
        jsr     tdrive
@err:   jsr     err_box
        sec
        rts
@ok:    lda     #0
        sta     dirty
        lda     #<m_saved
        ldx     #>m_saved
        ldy     #0
        jsr     say
        clc
        rts

; Texte modifie : l'enregistrer ? C = 1 s'il faut renoncer (Annuler)
confirm_discard:
        lda     dirty
        bne     :+
        clc
        rts
:       jsr     tclr
        lda     #<m_modif
        ldx     #>m_modif
        jsr     tcat
        lda     #<b_ync
        sta     ptr1
        lda     #>b_ync
        sta     ptr1+1
        lda     #0
        sta     db_def
        lda     #2
        sta     db_esc
        lda     #<m_tmodif
        ldx     #>m_tmodif
        ldy     #3
        jsr     box
        cmp     #2
        beq     @cancel
        cmp     #0
        bne     @no
        lda     #0
        jmp     do_save_cmd             ; C = 1 si non enregistre
@no:    clc
        rts
@cancel:sec
        rts

; Charge newn
load_file:
        lda     #<m_reading
        ldx     #>m_reading
        ldy     #0
        jsr     say
        jsr     render_all
        lda     #<newn
        sta     ptr1
        lda     #>newn
        sta     ptr1+1
        jsr     fio_load
        sta     r_ret
        cmp     #FIO_NOFILE
        bne     :+
        lda     #<m_nofile
        ldx     #>m_nofile
        ldy     #1
        jmp     say
:       cmp     #FIO_ERR
        bne     @ok
        lda     tlen
        ora     tlen+1
        bne     @ok
        jsr     tclr                    ; rien lu
        lda     #<m_cantread
        ldx     #>m_cantread
        jsr     tcat
        jsr     tdrive
        jsr     new_doc
        lda     #0
        sta     fname
        jsr     clrmsg
        jmp     err_box
@ok:    namecpy fname, newn
        jsr     new_doc
        jsr     clrmsg
        lda     r_ret
        beq     @done
        lda     #0                      ; texte incomplet : ne pas ecraser
        sta     fname                   ; l'original avec
        lda     #1
        sta     dirty
        jsr     tclr
        lda     r_ret
        cmp     #FIO_NOMEM
        bne     :+
        lda     #<m_toobig
        ldx     #>m_toobig
        jsr     tcat
        jmp     :++
:       lda     #<m_rderr
        ldx     #>m_rderr
        jsr     tcat
:       lda     #<m_other
        ldx     #>m_other
        jsr     tcat
        jsr     err_box
@done:  rts

clrmsg: lda     #0
        sta     msg
        sta     msg+1
        inc     msg_gen
        rts

do_open:
        jsr     fdl_open                ; le nom d'abord : Annuler ne
        php                             ; touche a rien
        jsr     render_all
        plp
        bcc     :+
        rts
:       namecpy newn, fd_out
        lda     #<newn
        sta     ptr1
        lda     #>newn
        sta     ptr1+1
        jsr     fio_exists
        bcc     :+
        lda     #<m_nofile
        ldx     #>m_nofile
        ldy     #1
        jmp     say
:       jsr     confirm_discard
        bcs     :+
        jmp     load_file
:       rts

; ============================================================ recherche
; Casse repliee : les majuscules ($C1-$DA) deviennent minuscules
fold:   ldx     f_case
        bne     :+
        cmp     #$C1
        bcc     :+
        cmp     #$DB
        bcs     :+
        and     #$7F
:       rts

; Prepare la recherche de findstr
s_prep: ldx     #0
:       lda     findstr,x
        beq     :+
        inx
        bne     :-
:       stx     flen
        lda     findstr
        jsr     fold
        sta     f0
        sta     f1
        ldx     f_case
        bne     :+
        cmp     #$41
        bcc     :+
        cmp     #$5B
        bcs     :+
        ora     #$80
        sta     f1
:       ; lim = tlen - flen + 1
        sec
        lda     tlen
        sbc     flen
        sta     lim
        lda     tlen+1
        sbc     #0
        sta     lim+1
        bcc     @none
        inc     lim
        bne     :+
        inc     lim+1
:       rts
@none:  lda     #0
        sta     lim
        sta     lim+1
        rts

; Occurrence de findstr a partir de A/X ; C = 0 : trouvee, en A/X
search: sta     sp
        stx     sp+1
        jsr     s_prep
@seg:   lda     sp                      ; sp >= lim : fini
        cmp     lim
        lda     sp+1
        sbc     lim+1
        bcc     :+
        sec
        rts
:       ; fin du morceau : le trou s'il est avant lim, sinon lim
        lda     sp
        cmp     g0off
        lda     sp+1
        sbc     g0off+1
        bcs     @tolim                  ; apres le trou
        lda     g0off
        cmp     lim
        lda     g0off+1
        sbc     lim+1
        bcs     @tolim
        lda     g0off
        sta     seg
        lda     g0off+1
        sta     seg+1
        jmp     @scan
@tolim: lda     lim
        sta     seg
        lda     lim+1
        sta     seg+1
@scan:  lda     sp
        ldx     sp+1
        jsr     p2a
        sta     ptr3
        sta     a0
        stx     ptr3+1
        stx     a0+1
        sec                             ; w3 = seg - sp octets
        lda     seg
        sbc     sp
        sta     w3
        lda     seg+1
        sbc     sp+1
        sta     w3+1
        ldy     #0
        ldx     w3+1
        beq     @rest
@pg:    lda     (ptr3),y
        cmp     f0
        beq     @hit
        cmp     f1
        beq     @hit
        iny
        bne     @pg
        inc     ptr3+1
        dex
        bne     @pg
@rest:  ldx     w3
        beq     @next
@rb:    lda     (ptr3),y
        cmp     f0
        beq     @hit
        cmp     f1
        beq     @hit
        iny
        dex
        bne     @rb
@next:  lda     seg                     ; morceau suivant
        sta     sp
        lda     seg+1
        sta     sp+1
        jmp     @seg
@hit:   tya                             ; sp += (ptr3 + y) - a0
        clc
        adc     ptr3
        sta     tmp1
        lda     ptr3+1
        adc     #0
        sta     tmp2
        sec
        lda     tmp1
        sbc     a0
        sta     tmp1
        lda     tmp2
        sbc     a0+1
        sta     tmp2
        clc
        lda     sp
        adc     tmp1
        sta     sp
        lda     sp+1
        adc     tmp2
        sta     sp+1
        jsr     whole                   ; tout le mot ?
        bcc     @found
        inc     sp
        bne     :+
        inc     sp+1
:       jmp     @seg
@found: lda     sp
        ldx     sp+1
        clc
        rts


; findstr est-il en sp, selon les options ? C = 0 si oui
whole:  lda     #0
        sta     tmp3
@lp:    ldy     tmp3
        cpy     flen
        beq     @word
        lda     findstr,y
        jsr     fold
        sta     tmp4
        clc
        lda     sp
        adc     tmp3
        pha
        lda     sp+1
        adc     #0
        tax
        pla
        jsr     buf_at
        jsr     fold
        cmp     tmp4
        bne     @no
        inc     tmp3
        bne     @lp
@word:  lda     f_word
        beq     @yes
        lda     sp                      ; avant : debut ou pas une lettre
        ora     sp+1
        beq     :+
        lda     sp
        sec
        sbc     #1
        pha
        lda     sp+1
        sbc     #0
        tax
        pla
        jsr     buf_at
        jsr     isword
        bcs     @no
:       clc                             ; apres : fin ou pas une lettre
        lda     sp
        adc     flen
        sta     tmp1
        lda     sp+1
        adc     #0
        tax
        cpx     tlen+1
        bne     :+
        lda     tmp1
        cmp     tlen
:       bcs     @yes
        lda     tmp1
        jsr     buf_at
        jsr     isword
        bcs     @no
@yes:   clc
        rts
@no:    sec
        rts

; Texte propose : la selection si elle est courte et sur une rangee,
; sinon le mot sous le curseur
guess:  jsr     has_sel
        bcc     @word
        jsr     sel_ab
        mov16   ra, sa
        mov16   rb, sb
        jmp     @take
@word:  mov16   ra, cur
@back:  lda     ra
        ora     ra+1
        beq     @fwd0
        lda     ra
        sec
        sbc     #1
        pha
        lda     ra+1
        sbc     #0
        tax
        pla
        jsr     buf_at
        jsr     isword
        bcc     @fwd0
        dec16   ra
        jmp     @back
@fwd0:  mov16   rb, ra
@fwd:   cmp16   rb, tlen
        bcs     @take
        ld16    rb
        jsr     buf_at
        jsr     isword
        bcc     @take
        inc16   rb
        jmp     @fwd
@take:  sec                             ; longueur dans [1, 31]
        lda     rb
        sbc     ra
        sta     tmp5
        lda     rb+1
        sbc     ra+1
        bne     @out
        lda     tmp5
        beq     @out
        cmp     #32
        bcs     @out
        ldy     #0                      ; pas de RETURN dedans
@chk:   sty     tmp6
        clc
        tya
        adc     ra
        pha
        lda     ra+1
        adc     #0
        tax
        pla
        jsr     buf_at
        cmp     #NL
        beq     @out
        ldy     tmp6
        sta     t,y
        iny
        cpy     tmp5
        bne     @chk
:       dey
        lda     t,y
        sta     findstr,y
        tya
        bne     :-
        ldy     tmp5
        lda     #0
        sta     findstr,y
@out:   rts

; Element X de la boite fdlg : type A et les 6 octets qui suivent l'appel
; (rangee, colonne, largeur, hauteur, texte)
cset:   sta     tmp1
        pla
        sta     ptr4
        pla
        sta     ptr4+1
        jsr     ctl_ptr
        ldy     #15
        lda     #0
:       sta     (c_ptr),y
        dey
        bpl     :-
        lda     tmp1
        ldy     #F_TYPE
        sta     (c_ptr),y
        ldy     #1
:       lda     (ptr4),y
        sta     (c_ptr),y               ; F_ROW..F_TEXT+1 = 1..6
        iny
        cpy     #7
        bcc     :-
        clc
        lda     ptr4+1
        adc     #0
        pha
        lda     ptr4
        adc     #6
        bcc     :+
        tay                             ; (retenue : page suivante)
        pla
        adc     #0
        pha
        tya
:       pha                             ; X garde l'indice de l'element
        rts

; Champ de saisie : X = element, A/Y = tampon
cbuf:   sta     tmp1
        sty     tmp2
        jsr     ctl_ptr
        lda     tmp1
        ldy     #F_BUF
        sta     (c_ptr),y
        iny
        lda     tmp2
        sta     (c_ptr),y
        lda     #31
        ldy     #F_MAX
        sta     (c_ptr),y
        rts

; Boite Chercher (A = 0) ou Remplacer (A = 1). Rend A = bouton - defaut :
; Chercher : 0 = OK ; Remplacer : 0 = Verifier, 1 = Tout ; C = 1 :
; Annuler (ou rien a chercher)
find_box:
        sta     ask
        jsr     guess
        lda     #<fctl
        sta     fdlg+D_CTL
        lda     #>fctl
        sta     fdlg+D_CTL+1
        lda     #<fdlg
        sta     d_ptr
        lda     #>fdlg
        sta     d_ptr+1
        lda     #0
        sta     fdlg+D_HOOK
        sta     fdlg+D_HOOK+1
        lda     ask
        bne     @rep
        lda     #<m_tfind
        sta     fdlg+D_TITLE
        lda     #>m_tfind
        sta     fdlg+D_TITLE+1
        ldx     #0
        lda     #DC_TEXT
        jsr     cset
        .byte   2, 2, 0, 0
        .word   m_lfind
        ldx     #1
        lda     #DC_EDIT
        jsr     cset
        .byte   2, 14, 21, 0
        .word   0
        lda     #<findstr
        ldy     #>findstr
        jsr     cbuf
        ldx     #2
        lda     #DC_CHECK
        jsr     cset
        .byte   4, 3, 0, 0
        .word   m_case
        ldx     #3
        lda     #DC_CHECK
        jsr     cset
        .byte   5, 3, 0, 0
        .word   m_word
        ldx     #4
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_ok
        ldx     #5
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_cancel
        lda     #2
        sta     ic
        lda     #7
        sta     fdlg+D_SEP
        lda     #6
        sta     fdlg+D_NC
        lda     #4
        sta     fdlg+D_DEF
        lda     #5
        sta     fdlg+D_CANCEL
        jmp     @run
@rep:   lda     #<m_trep
        sta     fdlg+D_TITLE
        lda     #>m_trep
        sta     fdlg+D_TITLE+1
        ldx     #0
        lda     #DC_TEXT
        jsr     cset
        .byte   2, 2, 0, 0
        .word   m_lfind2
        ldx     #1
        lda     #DC_EDIT
        jsr     cset
        .byte   2, 14, 21, 0
        .word   0
        lda     #<findstr
        ldy     #>findstr
        jsr     cbuf
        ldx     #2
        lda     #DC_TEXT
        jsr     cset
        .byte   5, 2, 0, 0
        .word   m_lrep
        ldx     #3
        lda     #DC_EDIT
        jsr     cset
        .byte   5, 14, 21, 0
        .word   0
        lda     #<repstr
        ldy     #>repstr
        jsr     cbuf
        ldx     #4
        lda     #DC_CHECK
        jsr     cset
        .byte   7, 3, 0, 0
        .word   m_case
        ldx     #5
        lda     #DC_CHECK
        jsr     cset
        .byte   8, 3, 0, 0
        .word   m_word
        ldx     #6
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_verify
        ldx     #7
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_all
        ldx     #8
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_cancel
        lda     #4
        sta     ic
        lda     #10
        sta     fdlg+D_SEP
        lda     #9
        sta     fdlg+D_NC
        lda     #6
        sta     fdlg+D_DEF
        lda     #8
        sta     fdlg+D_CANCEL
@run:   lda     fdlg+D_SEP
        clc
        adc     #3
        sta     fdlg+D_H
        lda     #38
        sta     fdlg+D_W
        lda     #1
        sta     fdlg+D_FOCUS
        ldx     ic                      ; les cases
        jsr     ctl_ptr
        lda     f_case
        ldy     #F_VAL
        sta     (c_ptr),y
        ldx     ic
        inx
        jsr     ctl_ptr
        lda     f_word
        ldy     #F_VAL
        sta     (c_ptr),y
        lda     #<fdlg
        ldx     #>fdlg
        jsr     dlg_run
        sta     r_ret
        jsr     render_all
        lda     r_ret
        cmp     fdlg+D_CANCEL
        beq     @no
        lda     findstr
        beq     @no
        lda     #<fdlg                  ; (render_all a pu changer d_ptr)
        sta     d_ptr
        lda     #>fdlg
        sta     d_ptr+1
        ldx     ic
        jsr     ctl_ptr
        ldy     #F_VAL
        lda     (c_ptr),y
        sta     f_case
        ldx     ic
        inx
        jsr     ctl_ptr
        ldy     #F_VAL
        lda     (c_ptr),y
        sta     f_word
        lda     r_ret
        sec
        sbc     fdlg+D_DEF
        clc
        rts
@no:    sec
        rts

; Chercher (A = 1 : Suivant, sans boite si l'on sait quoi chercher)
do_find:
        cmp     #0
        bne     :+
        jmp     @box
:       lda     findstr
        bne     @go
@box:   lda     #0
        jsr     find_box
        bcc     @go
        rts
@go:    jsr     has_sel
        bcc     :+
        jsr     sel_ab
        ldx     sa+1
        lda     sa
        clc
        adc     #1
        bcc     @s
        inx
        bne     @s
:       ld16    cur
@s:     jsr     search
        bcc     @sel
        lda     #0
        tax
        jsr     search
        bcs     @none
        pha
        txa
        pha
        lda     #<m_wrap
        ldx     #>m_wrap
        ldy     #0
        jsr     say
        pla
        tax
        pla
@sel:   ldy     flen
        jmp     select_at
@none:  lda     #<m_notfound
        ldx     #>m_notfound
        ldy     #0
        jmp     say

; ------------------------------------------------------------ remplacer
; Remplace les occurrences dans [ra, rb) ; ask : demander a chaque fois.
; cnt += nombre de remplacements ; stop = 1 si Annuler ou memoire pleine
replace_range:
        lda     #0
        sta     stop
        sta     rl
:       ldy     rl
        lda     repstr,y
        beq     :+
        inc     rl
        bne     :-
:       mov16   tw, ra
        mov16   tw2, rb
        lda     #0                      ; R_NONE
        jsr     u_begin
        mov16   rr, ra
@lp:    ld16    rr
        jsr     search
        bcc     @fx3
        jmp     @end
@fx3:
        st16    rr
        clc                             ; rr + n <= rb ?
        adc     flen
        sta     tmp1
        txa
        adc     #0
        cmp     rb+1
        bne     :+
        lda     tmp1
        cmp     rb
        beq     @in
:       bcc     @fx2
       jmp     @end
@fx2:
@in:    lda     ask
        beq     @do
        ld16    rr
        ldy     flen
        jsr     select_at
        jsr     render_all
        lda     crow
        clc
        adc     #TROW0
        sta     dlg_avoid
        jsr     tclr
        lda     #<m_repq
        ldx     #>m_repq
        jsr     tcat
        lda     #<b_ync
        sta     db_btns
        lda     #>b_ync
        sta     db_btns+1
        lda     #<m_trep
        sta     db_title
        lda     #>m_trep
        sta     db_title+1
        lda     #<t
        sta     db_text
        lda     #>t
        sta     db_text+1
        lda     #3
        sta     db_n
        lda     #0
        sta     db_def
        lda     #2
        sta     db_esc
        jsr     dlg_box
        pha
        lda     #$FF
        sta     dlg_avoid
        pla
        cmp     #2
        bne     :+
        inc     stop
        jmp     @end
:       cmp     #1
        bne     @do
        clc                             ; Non : la suivante
        lda     rr
        adc     flen
        sta     rr
        bcs     @fx1
        jmp     @lp
@fx1:
        inc     rr+1
        jmp     @lp
@do:    mov16   w1, rr
        lda     flen
        sta     w2
        lda     #0
        sta     w2+1
        jsr     del_range
        lda     #<repstr
        sta     ptr1
        lda     #>repstr
        sta     ptr1+1
        lda     rl
        sta     w2
        lda     #0
        sta     w2+1
        jsr     ins_raw
        bcc     :+
        inc     stop
        jmp     @end
:       clc                             ; rb += rl - n ; rr += rl
        lda     rb
        adc     rl
        sta     rb
        bcc     :+
        inc     rb+1
:       sec
        lda     rb
        sbc     flen
        sta     rb
        bcs     :+
        dec     rb+1
:       clc
        lda     rr
        adc     rl
        sta     rr
        bcc     :+
        inc     rr+1
:       inc16   cnt
        jmp     @lp
@end:   lda     #$FF
        sta     anchor
        sta     anchor+1
        lda     u_have
        beq     @done
        lda     cnt
        ora     cnt+1
        bne     @keep
        jmp     u_forget
@keep:  mov16   r_a, ra                 ; le passage, une fois remplace
        mov16   r_n, rb
        sub16   r_n, ra
        ldy     #ST_UINS
        jsr     st_set
        bcc     @done
        jsr     hist_yield
        bcc     @keep
        jsr     u_fail
@done:  rts

; Derniere occurrence a partir de A/X et avant la limite seg (seg = $FFFF :
; aucune) -> last ; C = 1 si aucune
lastocc:jsr     search
        bcc     :+
        rts
:       st16    last
@lp:    clc
        adc     flen
        bcc     :+
        inx
:       jsr     search
        bcs     @end
        st16    tmp5w
        clc                             ; r + n <= seg ?
        adc     flen
        sta     tmp1
        txa
        adc     #0
        cmp     seg2+1
        bne     :+
        lda     tmp1
        cmp     seg2
        beq     :++
:       bcs     @end
:       mov16   last, tmp5w
        ld16    last
        jmp     @lp
@end:   clc
        rts

        .bss
tmp5w:  .res    2
seg2:   .res    2
        .segment "HICODE"
do_replace:
        lda     #1
        jsr     find_box
        bcc     :+
        rts
:       sta     tmp1
        lda     #0
        sta     cnt
        sta     cnt+1
        lda     #$FF
        sta     seg2
        sta     seg2+1
        lda     tmp1
        beq     @ask
        ; Tout : de la premiere a la derniere, sans demander
        lda     #0
        sta     ask
        tax
        jsr     search
        bcc     :+
        jmp     @nf
:       st16    ra
        jsr     lastocc
        jsr     set_rb
        jsr     replace_range
        jmp     @report
@ask:   lda     #1
        sta     ask
        jsr     has_sel                 ; a partir du curseur...
        bcc     :+
        jsr     sel_ab
        mov16   start, sa
        jmp     :++
:       mov16   start, cur
:       ld16    start
        jsr     search
        bcs     @wrap
        st16    ra
        jsr     lastocc
        jsr     set_rb
        jsr     replace_range
        lda     stop
        bne     @report
@wrap:  lda     start                   ; ...puis du debut
        ora     start+1
        beq     @check
        mov16   seg2, start
        lda     #0
        tax
        jsr     search
        bcs     @check
        st16    ra
        clc                             ; r + n <= start ?
        adc     flen
        sta     tmp1
        txa
        adc     #0
        cmp     start+1
        bne     :+
        lda     tmp1
        cmp     start
        beq     :++
:       bcs     @check
:       ld16    ra
        jsr     lastocc
        jsr     set_rb
        jsr     replace_range
@check: lda     cnt
        ora     cnt+1
        bne     @report
        lda     stop
        bne     @report
        lda     #0
        tax
        jsr     search
        bcc     @report
@nf:    lda     #<m_notfound
        ldx     #>m_notfound
        ldy     #0
        jmp     say
@report:jsr     tclr
        lda     cnt
        ldx     cnt+1
        jsr     tnum
        lda     #<m_nrep
        ldx     #>m_nrep
        jsr     tcat
        lda     cnt+1
        bne     :+
        lda     cnt
        cmp     #2
        bcc     :++
:       lda     #'s'
        jsr     tch
:       lda     #<t
        ldx     #>t
        ldy     #0
        jmp     say

set_rb: mov16   rb, last
        clc
        lda     rb
        adc     flen
        sta     rb
        bcc     :+
        inc     rb+1
:       rts

; ============================================================ clavier
keys_box:
        lda     #<fctl
        sta     fdlg+D_CTL
        lda     #>fctl
        sta     fdlg+D_CTL+1
        lda     #<fdlg
        sta     d_ptr
        lda     #>fdlg
        sta     d_ptr+1
        ldx     #0
        lda     #DC_LIST
        jsr     cset
        .byte   1, 1, 36, 17
        .word   0
        lda     #<keys_tab
        ldy     #F_ITEM
        sta     (c_ptr),y
        iny
        lda     #>keys_tab
        sta     (c_ptr),y
        lda     #NKEYS
        ldy     #F_N
        sta     (c_ptr),y
        lda     #1
        ldy     #F_RO
        sta     (c_ptr),y
        ldx     #1
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   m_ok
        lda     #<m_tkeys
        sta     fdlg+D_TITLE
        lda     #>m_tkeys
        sta     fdlg+D_TITLE+1
        lda     #38
        sta     fdlg+D_W
        lda     #21
        sta     fdlg+D_H
        lda     #18
        sta     fdlg+D_SEP
        lda     #2
        sta     fdlg+D_NC
        lda     #1
        sta     fdlg+D_DEF
        sta     fdlg+D_CANCEL
        lda     #0
        sta     fdlg+D_FOCUS
        sta     fdlg+D_HOOK
        sta     fdlg+D_HOOK+1
        lda     #<fdlg
        ldx     #>fdlg
        jsr     dlg_run
        jmp     render_all

; ============================================================ textes
        .segment "HICODE"
m_ok:      .byte "OK", 0
m_cancel:  .byte "Annuler", 0
m_yes:     .byte "Oui", 0
m_no:      .byte "Non", 0
b_ok:      .word m_ok
b_yesno:   .word m_yes, m_no
b_ync:     .word m_yes, m_no, m_cancel
m_tabout:  .byte "A propos de ED", 0
m_about:   .byte "ED version 6.1-c64 (assembleur)", 13, 13
           .byte "Editeur de texte facon EDIT", 13
           .byte "pour Commodore 64", 13, 13
           .byte "Texte    : ", 0
m_res:     .byte 13, "Reserves : ", 0
m_oct:     .byte " octets", 0
m_tsaveas: .byte "Enregistrer sous", 0
m_exists:  .byte 13, "existe deja. Le remplacer ?", 0
m_saving:  .byte "Enregistrement...", 0
m_saved:   .byte "Texte enregistre", 0
m_verif:   .byte "Le texte n'a PAS ete enregistre :", 13
           .byte "la relecture a echoue.", 13
           .byte "L'original est intact.", 0
m_notsaved:.byte "Le texte n'a PAS ete enregistre.", 13
           .byte "Disquette pleine ou protegee ?", 13, 13, 0
m_tmodif:  .byte "Modifications", 0
m_modif:   .byte "Le texte a ete modifie depuis", 13
           .byte "le dernier enregistrement.", 13, 13
           .byte "L'enregistrer maintenant ?", 0
m_reading: .byte "Lecture...", 0
m_nofile:  .byte "Fichier introuvable", 0
m_cantread:.byte "Lecture impossible.", 13, 13, 0
m_toobig:  .byte "Le fichier est trop grand :", 13
           .byte "seul son debut a ete charge.", 13, 13, 0
m_rderr:   .byte "Erreur de lecture : le fichier", 13
           .byte "n'a pas ete lu en entier.", 13, 13, 0
m_other:   .byte "Enregistrez-le sous un autre nom", 13
           .byte "pour ne pas ecraser l'original.", 0
m_tfind:   .byte "Chercher", 0
m_trep:    .byte "Remplacer", 0
m_lfind:   .byte "Chercher :", 0
m_lfind2:  .byte "Chercher  :", 0
m_lrep:    .byte "Remplacer :", 0
m_case:    .byte "Majuscules/minuscules", 0
m_word:    .byte "Mot entier", 0
m_verify:  .byte "Verifier", 0
m_all:     .byte "Tout", 0
m_wrap:    .byte "Recherche reprise au debut", 0
m_notfound:.byte "Texte introuvable", 0
m_repq:    .byte "Remplacer cette occurrence ?", 0
m_nrep:    .byte " remplacement", 0
m_tkeys:   .byte "Clavier", 0

.macro  ktxt    s
        .local  L
        .pushseg
        .segment "HIDATA"
L:      .byte   s, 0
        .popseg
        .word   L
.endmacro

keys_tab:
        ktxt    "FICHIER"
        ktxt    "  CTRL+N     Nouveau"
        ktxt    "  CTRL+O     Ouvrir"
        ktxt    "  CTRL+S     Enregistrer"
        ktxt    "  Maj+CTRL+S Enregistrer sous"
        ktxt    "  CTRL+Q     Quitter"
        ktxt    ""
        ktxt    "EDITION"
        ktxt    "  CTRL+Z     Annuler"
        ktxt    "  CTRL+Y     Refaire"
        ktxt    "  Maj+CTRL+Z Refaire"
        ktxt    "  CTRL+X     Couper"
        ktxt    "  CTRL+C     Copier"
        ktxt    "  CTRL+V     Coller"
        ktxt    "  CTRL+A     Tout selectionner"
        ktxt    "  CTRL+I     Insertion/rempl."
        ktxt    ""
        ktxt    "RECHERCHE"
        ktxt    "  CTRL+F     Chercher"
        ktxt    "  CTRL+G, F3 Suivant"
        ktxt    "  CTRL+H     Remplacer"
        ktxt    ""
        ktxt    "DEPLACEMENTS"
        ktxt    "  CRSR       Caractere, rangee"
        ktxt    "  HOME, CLR  Debut/fin rangee"
        ktxt    "  F5, F7     Page prec./suiv."
        ktxt    "  CTRL+CRSR  Mot, paragraphe"
        ktxt    "  CTRL+HOME  Debut du texte"
        ktxt    "  CTRL+CLR   Fin du texte"
        ktxt    "  Maj inverse le sens des CRSR"
        ktxt    ""
        ktxt    "SELECTION"
        ktxt    "  C= + deplacement"
        ktxt    "  RUN/STOP   Deselectionne"
        ktxt    ""
        ktxt    "EFFACEMENT"
        ktxt    "  DEL        Caractere a gauche"
        ktxt    "  INST       Caractere a droite"
        ktxt    "  CTRL+DEL   Mot a gauche"
        ktxt    "  CTRL+INST  Mot a droite"
        ktxt    ""
        ktxt    "MENUS ET BOITES"
        ktxt    "  C=, F8     Barre de menus"
        ktxt    "  C=+F,E,R,A Ouvre un menu"
        ktxt    "  <-, Maj+<- Elem. suiv./prec."
        ktxt    "  RUN/STOP   Annuler"
        ktxt    "  F1         Cette liste"
        ktxt    "  CTRL+P     A propos de ED"
NKEYS = (* - keys_tab) / 2
