;
; main.s - ED : demarrage, boucle principale, edition, annulation
;
; Boucle principale : on lit une touche, on l'execute, et on ne redessine
; que s'il ne reste plus de touche en attente. Les repetitions rapides ne
; s'accumulent donc jamais en retard.

        .include "ed.inc"

        .import scr_init, scr_done, scr_begin, scr_flush, scr_cursor
        .import scr_shape, scr_blink, scr_fill, scr_puts, scr_over
        .import scr_attr, rowlo, rowhi, sbar_bg
        .import kbd_init, kbd_done, kbd_pending, kbd_get, kbd_alttap
        .import kbd_altdown, key_cmd, printable, kbd_flush
        .import buf_reset, buf_at, buf_ins1, buf_del, buf_rfind_nl
        .import buf_find_nl, buf_free, gap_idle
        .import st_clear, st_len, st_set, st_putc, st_unputc, st_pushc
        .import st_insert, st_copy, st_get, jn_push, jn_pop, jn_drop_oldest
        .import lay_row, row_start, rows_back, render, find_cursor
        .import lay_ins, lay_del, lay_reset, l_next
        .import shown_lo, shown_hi, crow, ccol, sel_a, sel_b, sel_on
        .import mnu_run, mnu_bar, mnu_alt
        .import do_open, do_save_cmd, do_find, do_replace, keys_box
        .import about_box, confirm_discard

        .import __BSS_RUN__, __BSS_SIZE__, copy_fwd
        .import __HICODE_LOAD__, __HICODE_RUN__, __HICODE_SIZE__
        .import __HIDATA_LOAD__, __HIDATA_RUN__, __HIDATA_SIZE__
        .export say, render_all, del_range, ins_raw, new_doc, cur_dirty
        .export cmd_ok, quit, fname, dirty, has_sel, sel_ab, sa, sb
        .export u_begin, u_forget, u_fail, u_have, hist_yield, select_at
        .export set_cur, isword, insmode, ins_store, sv_cur
        .export tw, tw2, msg, msg_gen
        .import dlg_avoid

        .segment "LOADADDR"
        .word   $0801

        .segment "EXEHDR"
        .word   hdr_end                 ; 10 SYS 2061
        .word   10
        .byte   $9E, "2061", 0
hdr_end:.word   0

        .bss
zpsave:  .res   $8E                     ; la page zero du BASIC
spsave:  .res   1
goal:    .res   1                       ; colonne visee par Haut/Bas, $FF
insmode: .res   1
dirty:   .res   1
neednorm:.res   1
quit:    .res   1
msg:     .res   2                       ; message de la barre d'etat, 0
msg_warn:.res   1
msg_t:   .res   1                       ; top d'horloge de son affichage
msg_gen: .res   1
bar_hot: .res   1
shown_hot:.res  1
st_gen:  .res   1                       ; ce que montre la barre d'etat
st_none: .res   1
st_pct:  .res   1
pctbuf:  .res   5
thumb:   .res   1                       ; rangee du pave, $FF : a dessiner
fname:   .res   NAMELEN                 ; "8:nom", vide : sans nom
title_l: .res   SCOLS                   ; titre affiche
title_b: .res   SCOLS
sa:      .res   2                       ; selection
sb:      .res   2
sv_cur:  .res   2
k_key:   .res   1
k_sel:   .res   1
cmd:     .res   1
u_have:  .res   1                       ; une modification courante existe
u_undone:.res   1                       ; ...et elle est annulee
u_lost:  .res   1                       ; la derniere n'a pu etre memorisee
u_run:   .res   1                       ; groupe qui peut encore s'allonger
u_keep:  .res   1                       ; la commande en cours l'a allonge
u_p:     .res   2
u_kind:  .res   1
pu_row:  .res   1                       ; pages : rangee du curseur
pu_n:    .res   1
tw:      .res   2
tw2:     .res   2
tw3:     .res   2

R_NONE  = 0
R_TYPE  = 1                             ; frappe
R_BKSP  = 2                             ; DEL
R_DEL   = 3                             ; INST

NONE    = $FFFF

        .code

; ============================================================ demarrage
start:
        ; les variables (BSS) a zero : ld65 ne les met pas dans le fichier
        lda     #<__BSS_RUN__
        sta     $FB
        lda     #>__BSS_RUN__
        sta     $FC
        ldx     #>__BSS_SIZE__
        ldy     #0
        tya
@zp:    cpx     #0
        beq     @zl
@zpg:   sta     ($FB),y
        iny
        bne     @zpg
        inc     $FC
        dex
        jmp     @zp
@zl:    cpy     #<__BSS_SIZE__
        beq     @zd
        sta     ($FB),y
        iny
        bne     @zl
@zd:    ldx     #0                      ; page zero du BASIC ($02-$8F)
@zs:    lda     $02,x
        sta     zpsave,x
        inx
        cpx     #$8E
        bne     @zs
        tsx
        stx     spsave
        lda     hi_done                 ; HICODE en $E000 (une seule fois :
        bne     :+                      ; ensuite, le texte recouvre l'image)
        ldx     #0
        jsr     hi_copy
        ldx     #6
        jsr     hi_copy
        inc     hi_done
:       jsr     kbd_init                ; (vecteur d'interruption en RAM)
        lda     #$35                    ; BASIC et KERNAL masques
        sta     $01
        jsr     scr_init
        jsr     buf_reset
        lda     #0
        sta     fname
        sta     msg
        sta     msg+1
        sta     quit
        sta     bar_hot
        lda     #$FF
        sta     dlg_avoid
        lda     #1
        sta     insmode
        lda     #$FF
        sta     shown_hot
        sta     thumb
        sta     st_gen
        jsr     new_doc

main_loop:
        lda     quit
        bne     @bye
        lda     #0
        sta     k_key
        jsr     kbd_pending
        bne     @get
        jsr     render_all
@wait:  jsr     kbd_pending             ; attente du clavier
        bne     @get
        jsr     kbd_alttap              ; C= seul : la barre de menus
        bcc     :+
        lda     #K_ALTTAP
        sta     k_key
        lda     #0
        sta     k_sel
        jmp     @have
:       jsr     kbd_altdown             ; C= enfonce : lettres d'acces
        beq     :+
        lda     #1
:       cmp     bar_hot
        beq     :+
        sta     bar_hot
        jsr     render_all
:       lda     msg+1                   ; l'information a assez dure (3 s)
        beq     @blink
        lda     msg_warn
        bne     @blink
        lda     $A2
        sec
        sbc     msg_t
        cmp     #150                    ; 3 s (horloge a 50 Hz, voir scr.s)
        bcc     @blink
        lda     #0
        sta     msg+1
        jsr     render_all
@blink: jsr     gap_idle                ; le trou suit le curseur
        jsr     scr_blink
        jmp     @wait
@get:   jsr     kbd_get
        sta     k_key
        lda     k_shift
        sta     k_sel
@have:  lda     #0
        sta     bar_hot
        sta     msg+1                   ; le message s'efface a la touche
        jsr     handle
        jmp     main_loop
@bye:   jsr     scr_done
        jsr     kbd_done
        ldx     #0
@zr:    lda     zpsave,x
        sta     $02,x
        inx
        cpx     #$8E
        bne     @zr
        lda     #$37
        sta     $01
        lda     #147                    ; ecran efface
        jsr     $FFD2
        lda     #142                    ; jeu majuscules, comme au BASIC
        jsr     $FFD2
        ldx     spsave
        txs
        rts

; Recopie un segment de son image a son adresse d'execution (X : 0 pour
; HICODE, 6 pour HIDATA)
hi_copy:
        ldy     #0
:       lda     hi_segs,x
        sta     h_src,y
        inx
        iny
        cpy     #6
        bcc     :-
        jmp     copy_fwd

        .rodata
hi_segs:.word   __HICODE_LOAD__, __HICODE_RUN__, __HICODE_SIZE__
        .word   __HIDATA_LOAD__, __HIDATA_RUN__, __HIDATA_SIZE__
        .data
hi_done:.byte   0
        .code

; ============================================================ messages
; Message dans la barre d'etat : A/X = texte, Y = 1 pour un avertissement
say:
        sta     msg
        stx     msg+1
        sty     msg_warn
        lda     $A2
        sta     msg_t
        inc     msg_gen
        rts

; ============================================================ etat
; C = 1 s'il y a une selection
has_sel:
        lda     anchor+1
        cmp     #$FF
        bne     :+
        lda     anchor
        cmp     #$FF
        beq     @no
:       lda     anchor
        cmp     cur
        bne     @yes
        lda     anchor+1
        cmp     cur+1
        bne     @yes
@no:    clc
        rts
@yes:   sec
        rts

; sa, sb : bornes de la selection (avec has_sel)
sel_ab:
        cmp16   anchor, cur
        bcs     :+
        mov16   sa, anchor
        mov16   sb, cur
        rts
:       mov16   sa, cur
        mov16   sb, anchor
        rts

; cur = A/X (au plus tlen)
set_cur:
        st16    cur
        cmp16   tlen, cur
        bcs     :+
        mov16   cur, tlen
:       rts

; Deplace le curseur en A/X ; k_sel : en selectionnant
move_to:
        pha
        lda     k_sel
        beq     @nosel
        lda     anchor+1
        and     anchor
        cmp     #$FF
        bne     @set
        mov16   anchor, cur
        jmp     @set
@nosel: lda     #$FF
        sta     anchor
        sta     anchor+1
@set:   pla
        jmp     set_cur

new_doc:
        jsr     lay_reset
        lda     #0
        sta     cur
        sta     cur+1
        sta     top
        sta     top+1
        sta     dirty
        sta     neednorm
        lda     #$FF
        sta     anchor
        sta     anchor+1
        sta     goal
        jmp     u_reset

cur_dirty:
        lda     #1
        sta     dirty
        rts

; ============================================================ edition
; Supprime le texte [w1, w1 + w2) ; le curseur va en w1
del_range:
        lda     #$FF
        sta     anchor
        sta     anchor+1
        lda     w2
        ora     w2+1
        bne     :+
        rts
:       ld16    w1
        jsr     set_cur
        jsr     lay_del
        jsr     buf_del
        ; top : decale si la suppression est avant lui
        cmp16   w1, top
        bcs     @after
        mov16   tw, w1                  ; b = w1 + w2
        add16   tw, w2
        cmp16   top, tw
        bcc     :+
        sub16   top, w2                 ; top >= b
        jmp     @norm
:       mov16   top, w1
@norm:  lda     #1
        sta     neednorm
        bne     @done
@after: lda     w1                      ; a = top : la coupure d'avant peut
        cmp     top                     ; changer
        bne     @done
        lda     w1+1
        cmp     top+1
        bne     @done
        lda     #1
        sta     neednorm
@done:  lda     #1
        sta     dirty
        rts

; w2 octets vont etre inseres au curseur : top et le suivi de l'affichage
need_norm:
        cmp16   cur, top
        bcs     :+
        add16   top, w2                 ; avant top : top recule
        lda     #1
        sta     neednorm
        bne     @lay
:       lda     cur                     ; sur top : la coupure d'avant
        cmp     top
        bne     @lay
        lda     cur+1
        cmp     top+1
        bne     @lay
        lda     #1
        sta     neednorm
@lay:   mov16   w1, cur
        jmp     lay_ins

; Insere la reserve Y au curseur ; A/X = nombre d'octets inseres
ins_store:
        sty     tmp3
        jsr     st_len
        st16    tw3                     ; voulu
        ora     tw3+1
        bne     :+
        rts
:       mov16   r_a, cur
        ldy     tmp3
        jsr     st_insert
        st16    tw2                     ; fait
        ora     tw2+1
        bne     :+
        lda     #<m_full
        ldx     #>m_full
        ldy     #1
        jsr     say
        lda     #0
        tax
        rts
:       cmp16   tw2, tw3
        bcs     :+
        lda     #<m_part
        ldx     #>m_part
        ldy     #1
        jsr     say
:       mov16   w2, tw2
        ; (le texte est deja insere : on rattrape top et l'affichage)
        jsr     need_norm
        add16   cur, tw2
        lda     #1
        sta     dirty
        ld16    tw2
        rts

; Insere w2 octets pris en ptr1 au curseur, sans memoriser pour
; l'annulation ; C = 1 si pas la place
        .import buf_insn
ins_raw:
        lda     w2
        ora     w2+1
        beq     @ok
        jsr     buf_free
        cpx     w2+1
        bne     :+
        cmp     w2
:       bcs     :+
        lda     #<m_full
        ldx     #>m_full
        ldy     #1
        jsr     say
        sec
        rts
:       mov16   w1, cur
        jsr     buf_insn
        jsr     need_norm
        add16   cur, w2
        lda     #1
        sta     dirty
@ok:    clc
        rts

; ============================================================ annulation
;
; Annulation a plusieurs niveaux, limitee seulement par la memoire des
; reserves (12 Ko sous la ROM, voir buf.s).
;
; La modification courante (position u_p, texte supprime UDEL, texte
; insere UINS) reste "ouverte" tant que la frappe peut l'allonger. Les
; precedentes sont rangees dans le journal JRN (pile) ; celles qu'on a
; annulees sont dans RED. Chronologiquement :
;
;      JRN (de la plus ancienne a la plus recente), courante,
;      puis RED (de la plus recente a la plus ancienne)
;
; Annuler remplace, en u_p, le texte insere par le texte supprime ;
; Refaire fait l'inverse. Une nouvelle modification vide RED.
;
; Les frappes successives forment une seule modification : une suite de
; caracteres tapes (DEL compris, pour corriger une faute), une suite de
; DEL, une suite de INST. Toute autre commande termine le groupe.
;
; Quand les reserves sont pleines, on oublie d'abord RED, puis les plus
; anciennes modifications : jamais la courante. Si une modification ne
; peut pas etre memorisee, tout l'historique est abandonne : il ne
; correspondrait plus au texte.

; Oublie la modification courante seulement
u_forget:
        ldy     #ST_UDEL
        jsr     st_clear
        ldy     #ST_UINS
        jsr     st_clear
        lda     #0
        sta     u_have
        sta     u_undone
        sta     u_run
        rts

; Oublie tout l'historique
u_reset:
        jsr     u_forget
        ldy     #ST_JRN
        jsr     st_clear
        ldy     #ST_RED
        jsr     st_clear
        lda     #0
        sta     u_lost
        rts

; Une modification n'a pas pu etre memorisee
u_fail:
        jsr     u_reset
        lda     #1
        sta     u_lost
        rts

; Libere de la place : "refaire" d'abord, puis les plus anciennes
; modifications (jamais la courante). C = 0 si quelque chose a ete libere.
hist_yield:
        ldy     #ST_RED
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     :+
        ldy     #ST_RED
        jsr     st_clear
        clc
        rts
:       ldy     #ST_JRN
        jmp     jn_drop_oldest          ; C = 1 si vide

; Ajoute l'octet A a la reserve Y de la modification courante ;
; C = 1 si impossible meme apres avoir fait de la place
u_putc:
        sta     tmp1
        sty     tmp2
@lp:    lda     tmp1
        ldy     tmp2
        jsr     st_putc
        bcc     @ok
        jsr     hist_yield
        bcc     @lp
        sec
@ok:    rts

; Le groupe en cours peut-il s'allonger en genre A ? Z = 1 si oui
u_cont:
        cmp     u_run
        bne     @no
        lda     u_have
        beq     @no
        lda     u_undone
        bne     @no
        lda     #0                      ; Z = 1
        rts
@no:    lda     #1                      ; Z = 0
        rts

; La modification courante rejoint le journal. C = 1 si elle n'a pas pu
; y etre rangee : l'historique est alors abandonne.
u_commit:
        lda     u_have
        bne     :+
        clc
        rts
:       lda     u_undone
        bne     @forget
        ldy     #ST_UDEL                ; vide ?
        jsr     st_len
        stx     tmp4
        ora     tmp4
        bne     @push
        ldy     #ST_UINS
        jsr     st_len
        stx     tmp4
        ora     tmp4
        bne     @push
@forget:jsr     u_forget
        clc
        rts
@push:  mov16   r_a, u_p
        ldy     #ST_JRN
        jsr     jn_push
        bcc     @ok
        ldy     #ST_JRN
        jsr     jn_drop_oldest
        bcc     @push
        jsr     u_reset
        sec
        rts
@ok:    jsr     u_forget
        clc
        rts

; Nouvelle modification en tw : [tw, tw2) va etre supprime ; A = genre
u_begin:
        sta     u_kind
        ldy     #ST_RED                 ; plus de "refaire"
        jsr     st_clear
        jsr     u_commit
        lda     #0
        sta     u_lost
        mov16   u_p, tw
@set:   mov16   r_a, tw
        mov16   r_n, tw2
        sub16   r_n, tw
        ldy     #ST_UDEL
        jsr     st_set
        bcc     @ok
        jsr     hist_yield
        bcc     @set
        jmp     u_fail
@ok:    lda     #1
        sta     u_have
        sta     u_keep
        lda     u_kind
        sta     u_run
        rts

; Suppression de [tw, tw2) d'un seul coup (selection, mot, couper)
del_rec:
        cmp16   tw, tw2
        bcs     :+
        lda     #R_NONE
        jsr     u_begin
:       mov16   w1, tw
        mov16   w2, tw2
        sub16   w2, tw
        jmp     del_range

del_sel_rec:
        jsr     has_sel
        bcc     :+
        jsr     sel_ab
        mov16   tw, sa
        mov16   tw2, sb
        jsr     del_rec
:       lda     #$FF
        sta     anchor
        sta     anchor+1
        rts

; DEL d'un caractere (sans selection)
bksp_char:
        ld16    cur
        sec
        sbc     #1
        bcs     :+
        dex
:       jsr     buf_at
        sta     tmp1                    ; le caractere efface
        ldy     #ST_UINS
        jsr     st_len
        st16    tw3                     ; li
        lda     #R_TYPE
        jsr     u_cont
        bne     @c2
        lda     tw3                     ; frappe en cours : li > 0 et
        ora     tw3+1                   ; cur = u_p + li ?
        beq     @c2
        mov16   tw, u_p
        add16   tw, tw3
        lda     tw
        cmp     cur
        bne     @c2
        lda     tw+1
        cmp     cur+1
        bne     @c2
        ldy     #ST_UINS                ; faute corrigee pendant la frappe
        jsr     st_unputc
        lda     #1
        sta     u_keep
        jmp     @del
@c2:    lda     tw3                     ; frappe ou DEL en cours, li = 0,
        ora     tw3+1                   ; cur = u_p : le groupe recule
        bne     @new
        lda     cur
        cmp     u_p
        bne     @new
        lda     cur+1
        cmp     u_p+1
        bne     @new
        lda     #R_TYPE
        jsr     u_cont
        beq     :+
        lda     #R_BKSP
        jsr     u_cont
        bne     @new
:       lda     tmp1
        ldy     #ST_UDEL
        jsr     st_pushc
        bcs     @new
        dec16   u_p
        lda     #1
        sta     u_keep
        jmp     @del
@new:   mov16   tw2, cur
        mov16   tw, cur
        dec16   tw
        lda     #R_BKSP
        jsr     u_begin
@del:   mov16   w1, cur
        dec16   w1
        lda     #1
        sta     w2
        lda     #0
        sta     w2+1
        jmp     del_range

; INST d'un caractere (sans selection) : efface a droite
del_char:
        lda     #R_DEL
        jsr     u_cont
        bne     @new
        ldy     #ST_UINS
        jsr     st_len
        stx     tmp4
        ora     tmp4
        bne     @new
        lda     cur
        cmp     u_p
        bne     @new
        lda     cur+1
        cmp     u_p+1
        bne     @new
        ld16    cur
        jsr     buf_at
        ldy     #ST_UDEL
        jsr     u_putc
        bcc     :+
        jsr     u_fail
        jmp     @del
:       lda     #1
        sta     u_keep
        jmp     @del
@new:   mov16   tw, cur
        mov16   tw2, cur
        inc16   tw2
        lda     #R_DEL
        jsr     u_begin
@del:   mov16   w1, cur
        lda     #1
        sta     w2
        lda     #0
        sta     w2+1
        jmp     del_range

; La courante ne convient pas : va chercher dans les journaux la
; modification a annuler (A = 0) ou a refaire (A = 1). C = 1 s'il n'y en
; a pas.
u_fetch:
        bne     @redo
        ldy     #ST_JRN
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @none
        lda     u_have
        beq     @pop
@park:  mov16   r_a, u_p                ; la courante, annulee, va dans RED
        ldy     #ST_RED
        jsr     jn_push
        bcc     :+
        ldy     #ST_JRN
        jsr     jn_drop_oldest
        bcc     @park
        bcs     @none
:       jsr     u_forget
@pop:   ldy     #ST_JRN
        jsr     jn_pop
        bcc     :+
        ldy     #ST_JRN
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @none
        jsr     hist_yield
        bcc     @pop
        bcs     @none
:       lda     #0
        sta     u_undone
        jmp     @got
@redo:  ldy     #ST_RED
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @none
        lda     u_have
        beq     @pop2
        jsr     u_commit
        bcs     @none
@pop2:  ldy     #ST_RED
        jsr     jn_pop
        bcs     @none
        lda     #1
        sta     u_undone
@got:   lda     #1
        sta     u_have
        mov16   u_p, r_a
        lda     #R_NONE
        sta     u_run
        clc
        rts
@none:  sec
        rts

; Annuler (A = 0) ou refaire (A = 1)
do_undo:
        sta     tmp5
        lda     u_have
        beq     @fetch
        lda     u_undone
        cmp     tmp5
        beq     @go
@fetch: lda     tmp5
        jsr     u_fetch
        bcc     @go
        lda     u_lost
        beq     :+
        lda     #<m_nundo
        ldx     #>m_nundo
        ldy     #1
        jmp     say
:       lda     tmp5
        bne     :+
        lda     #<m_noundo
        ldx     #>m_noundo
        ldy     #0
        jmp     say
:       lda     #<m_noredo
        ldx     #>m_noredo
        ldy     #0
        jmp     say
@go:    ; rem = ce qu'on enleve, want = ce qu'on remet
        ldy     #ST_UINS
        lda     tmp5
        beq     :+
        ldy     #ST_UDEL
:       jsr     st_len
        st16    w2
        mov16   w1, u_p
        lda     #$FF
        sta     anchor
        sta     anchor+1
        ld16    u_p
        jsr     set_cur
        lda     tmp5
        pha
        jsr     del_range
        pla
        sta     tmp5
        ldy     #ST_UDEL                ; remet
        lda     tmp5
        beq     :+
        ldy     #ST_UINS
:       sty     tmp4
        jsr     st_len
        st16    tw                      ; want
        ldy     tmp4
        lda     tmp5
        pha
        jsr     ins_store
        st16    tw2
        pla
        sta     tmp5
        cmp16   tw2, tw
        bcs     :+
        jmp     u_reset                 ; memoire pleine : a moitie fait
:       lda     tmp5                    ; annuler : texte retabli selectionne
        bne     :+
        lda     tw
        ora     tw+1
        beq     :+
        mov16   anchor, u_p
:       lda     tmp5
        eor     #1
        sta     u_undone
        lda     #R_NONE
        sta     u_run
        lda     tmp5
        bne     :+
        lda     #<m_undone
        ldx     #>m_undone
        ldy     #0
        jmp     say
:       lda     #<m_redone
        ldx     #>m_redone
        ldy     #0
        jmp     say

; Frappe du caractere A
type_char:
        sta     k_key
        jsr     has_sel
        bcc     @nosel
        jsr     sel_ab
        mov16   tw, sa
        mov16   tw2, sb
        lda     #R_TYPE
        jsr     u_begin
        mov16   w1, sa
        mov16   w2, sb
        sub16   w2, sa
        jsr     del_range
        jmp     @ovr
@nosel: lda     #R_TYPE
        jsr     u_cont
        bne     @new
        ldy     #ST_UINS                ; cur = u_p + li : la frappe continue
        jsr     st_len
        st16    tw
        add16   tw, u_p
        lda     tw
        cmp     cur
        bne     @new
        lda     tw+1
        cmp     cur+1
        bne     @new
        lda     #1
        sta     u_keep
        bne     @ovr
@new:   mov16   tw, cur
        mov16   tw2, cur
        lda     #R_TYPE
        jsr     u_begin
@ovr:   ; mode remplacement : le caractere sous le curseur s'en va
        lda     insmode
        bne     @ins
        lda     k_key
        cmp     #NL
        beq     @ins
        cmp16   cur, tlen
        bcs     @ins
        ld16    cur
        jsr     buf_at
        cmp     #NL
        beq     @ins
        ldx     u_have
        beq     :+
        ldy     #ST_UDEL
        jsr     u_putc
        bcc     :+
        jsr     u_fail
:       mov16   w1, cur
        lda     #1
        sta     w2
        lda     #0
        sta     w2+1
        jsr     del_range
@ins:   mov16   w1, cur
        lda     k_key
        jsr     buf_ins1
        bcc     :+
        lda     #<m_full
        ldx     #>m_full
        ldy     #1
        jmp     say
:       lda     u_have
        beq     :+
        lda     k_key
        ldy     #ST_UINS
        jsr     u_putc
        bcc     :+
        jsr     u_fail
:       lda     #1
        sta     w2
        lda     #0
        sta     w2+1
        jsr     need_norm
        inc16   cur
        lda     #1
        sta     dirty
        rts

; ============================================================ mouvements

; A/X : debut de la rangee du curseur (par la page affichee si possible)
cur_row:
        jsr     find_cursor
        bcs     :+
        ldx     crow
        lda     shown_lo,x
        pha
        lda     shown_hi,x
        tax
        pla
        rts
:       ld16    cur
        jmp     row_start

; A/X : debut de la rangee qui suit celle qui commence en A/X (tlen + 1
; apres la derniere)
next_row:
        st16    l_start
        lda     #0
        sta     l_draw
        jmp     lay_row

; A/X : position de la rangee A/X la plus proche de la colonne goal
pos_at_col:
        st16    tw
        jsr     next_row                ; derniere position : e - 1, ou tlen
        cmp16   tlen, l_next
        bcs     :+
        mov16   tw2, tlen
        jmp     @clamp
:       mov16   tw2, l_next
        dec16   tw2
@clamp: lda     goal                    ; r + goal, au plus la derniere
        clc
        adc     tw
        sta     tw3
        lda     tw+1
        adc     #0
        sta     tw3+1
        cmp16   tw3, tw2
        bcc     :+
        ld16    tw2
        rts
:       ld16    tw3
        rts

set_goal:
        lda     goal
        cmp     #$FF
        bne     @done
        jsr     find_cursor
        bcs     @far
        lda     ccol
        sta     goal
@done:  rts
@far:   ld16    cur                     ; hors page : par row_start
        jsr     row_start
        st16    tw
        lda     cur
        sec
        sbc     tw
        sta     goal
        rts

line_up:
        jsr     set_goal
        jsr     find_cursor             ; rangee precedente connue ?
        bcs     @slow
        ldx     crow
        beq     @slow
        lda     shown_lo-1,x
        pha
        lda     shown_hi-1,x
        tax
        pla
        jmp     @go
@slow:  jsr     cur_row
        st16    tw
        ora     tw+1
        bne     :+
        lda     k_sel
        beq     @done
        lda     #0
        tax
        jmp     move_to
:       ld16    tw
        sec
        sbc     #1
        bcs     :+
        dex
:       jsr     row_start
@go:    jsr     pos_at_col
        jmp     move_to
@done:  rts

line_down:
        jsr     set_goal
        jsr     cur_row
        jsr     next_row
        cmp16   tlen, l_next
        bcs     :+
        lda     k_sel
        beq     @done
        ld16    tlen
        jmp     move_to
:       ld16    l_next
        jsr     pos_at_col
        jmp     move_to
@done:  rts

; Page suivante : le curseur et le haut de la page descendent du meme
; nombre de rangees (20 au plus, moins pres de la fin du texte). Les
; rangees de la page affichee sont deja connues (shown) ; au-dela, on les
; decoupe.
page_down:
        jsr     set_goal
        jsr     cur_row
        st16    tw2                     ; r
        lda     #0
        sta     pu_n                    ; pas faits
        jsr     find_cursor             ; idx : rangee de r dans la page
        lda     crow
        bcc     :+
        lda     #$FF                    ; hors page
:       sta     pu_row
@lp:    lda     pu_n
        cmp     #TROWS - 1
        bcs     @end
        ldx     pu_row                    ; suivante : connue ou a decouper
        cpx     #TROWS
        bcs     @cut
        lda     shown_lo+1,x
        sta     l_next
        lda     shown_hi+1,x
        sta     l_next+1
        jmp     :+
@cut:   ld16    tw2
        jsr     next_row
:       cmp16   tlen, l_next            ; plus de rangee apres r
        bcc     @end
        mov16   tw2, l_next
        inc     pu_n
        lda     pu_row
        cmp     #$FF
        beq     @lp
        inc     pu_row
        jmp     @lp
@end:   lda     pu_n                    ; top descend d'autant
        beq     @mv
        jsr     find_cursor             ; (page a jour ?)
        bcs     @slow
        ldx     pu_n
        lda     shown_lo,x
        sta     top
        lda     shown_hi,x
        sta     top+1
        jmp     @mv
@slow:  ldx     pu_n                    ; page pas a jour : rangee par rangee
:       txa
        pha
        ld16    top
        jsr     next_row
        cmp16   tlen, l_next
        bcc     :+
        mov16   top, l_next
:       pla
        tax
        dex
        bne     :--
@mv:    ld16    tw2
        jsr     pos_at_col
        jmp     move_to

; Page precedente : le curseur et le haut de la page remontent de 20
; rangees (moins pres du debut)
page_up:
        jsr     set_goal
        jsr     find_cursor
        lda     crow
        bcc     :+
        lda     #$FF
:       sta     pu_row                    ; rangee du curseur dans la page
        ld16    top
        ldy     #TROWS - 1
        jsr     rows_back
        st16    tw3                     ; nouveau top
        lda     pu_row                    ; curseur hors page, ou haut du
        cmp     #$FF                    ; texte atteint : par rows_back
        beq     @back
        lda     tw3
        ora     tw3+1
        beq     @back
        ; sinon le curseur garde sa rangee dans la page : crow rangees
        ; apres le nouveau top
        mov16   tw2, tw3
        ldx     pu_row
        beq     @set
:       txa
        pha
        ld16    tw2
        jsr     next_row
        mov16   tw2, l_next
        pla
        tax
        dex
        bne     :-
        jmp     @set
@back:  jsr     cur_row
        ldy     #TROWS - 1
        jsr     rows_back
        st16    tw2
@set:   mov16   top, tw3
        ld16    tw2
        jsr     pos_at_col
        jmp     move_to

row_end:
        jsr     cur_row
        jsr     next_row
        cmp16   tlen, l_next
        bcs     :+
        ld16    tlen
        rts
:       ld16    l_next
        sec
        sbc     #1
        bcs     :+
        dex
:       rts

; C = 1 si A est une lettre (minuscule ou majuscule du PETSCII) ou un chiffre
isword:
        cmp     #'0'
        bcc     @no
        cmp     #'9' + 1
        bcc     @yes
        cmp     #$41
        bcc     @no
        cmp     #$5B
        bcc     @yes
        cmp     #$C1
        bcc     @no
        cmp     #$DB
        bcc     @yes
@no:    clc
        rts
@yes:   sec
        rts

; Debut du mot precedent / suivant (convention DOS et Word) : tw -> tw
word_left:
@sp:    lda     tw
        ora     tw+1
        beq     @done
        jsr     prev_isword
        bcc     @dec1
@w:     lda     tw
        ora     tw+1
        beq     @done
        jsr     prev_isword
        bcc     @done
        dec16   tw
        jmp     @w
@dec1:  dec16   tw
        jmp     @sp
@done:  rts

prev_isword:
        ld16    tw
        sec
        sbc     #1
        bcs     :+
        dex
:       jsr     buf_at
        jmp     isword

word_right:
@w:     cmp16   tw, tlen
        bcs     @done
        ld16    tw
        jsr     buf_at
        jsr     isword
        bcc     @sp
        inc16   tw
        jmp     @w
@sp:    cmp16   tw, tlen
        bcs     @done
        ld16    tw
        jsr     buf_at
        jsr     isword
        bcs     @done
        inc16   tw
        jmp     @sp
@done:  rts

para_up:
        mov16   tw, cur
        lda     tw                      ; juste apres un NL : on le saute
        ora     tw+1
        beq     @find
        mov16   tw2, tw
        dec16   tw2
        ld16    tw2
        jsr     buf_at
        cmp     #NL
        bne     @find
        mov16   tw, tw2
@find:  ld16    tw
        jsr     buf_rfind_nl
        bcc     :+
        lda     #$FF
        tax
:       clc
        adc     #1
        bcc     :+
        inx
:       rts

para_down:
        ld16    cur
        jsr     buf_find_nl
        bcc     :+
        ld16    tlen
        rts
:       clc
        adc     #1
        bcc     :+
        inx
:       rts

; ============================================================ ecran

SDIV    = SCOLS - 10                    ; separateur de la barre d'etat

; Barre d'etat : le message ou l'aide, puis la memoire occupee par le
; texte, en pour cent. Ecrite en blanc ; la couleur du fond de la barre
; (cyan, rouge pour un avertissement) est posee par l'interruption de
; balayage de scr.s, d'apres sbar_bg. A = 1 : tout redessiner.
draw_status:
        sta     tmp5
        ; pour cent occupes : tlen * 209 / 65536 (31 488 * 209 / 65536
        ; = 100,4 : 100 % quand le texte est plein)
        lda     #0
        sta     tmp1                    ; produit sur 24 bits : tmp1..3
        sta     tmp2
        sta     tmp3
        lda     tlen
        sta     w1
        lda     tlen+1
        sta     w1+1
        lda     #0
        sta     w2                      ; tlen decale, 24 bits : w1, w2
        lda     #209
        sta     tmp4
@mul:   lsr     tmp4
        bcc     :+
        clc
        lda     tmp1
        adc     w1
        sta     tmp1
        lda     tmp2
        adc     w1+1
        sta     tmp2
        lda     tmp3
        adc     w2
        sta     tmp3
:       asl     w1
        rol     w1+1
        rol     w2
        lda     tmp4
        bne     @mul
        lda     tmp5                    ; quelque chose a change ?
        bne     @draw
        lda     msg_gen
        cmp     st_gen
        bne     @draw
        ldx     #0                      ; message ou pas : comme affiche ?
        lda     msg+1
        bne     :+
        inx
:       cpx     st_none
        bne     @draw
        lda     tmp3
        cmp     st_pct
        bne     @draw
        rts
@draw:  lda     msg_gen
        sta     st_gen
        lda     tmp3
        sta     st_pct
        lda     #0
        sta     st_none
        lda     msg+1
        bne     :+
        inc     st_none
:       ldx     #C_CYAN                 ; fond de la barre
        lda     msg+1
        beq     :+
        lda     msg_warn
        beq     :+
        ldx     #C_LRED
:       stx     sbar_bg
        lda     #A_STAT
        sta     s_attr
        lda     #SROW
        sta     s_row
        lda     #0
        sta     s_col
        lda     #SCOLS
        sta     s_n
        lda     #' '
        jsr     scr_fill
        lda     #1
        sta     s_col
        lda     msg+1
        bne     :+
        lda     #<m_help
        ldx     #>m_help
        jmp     :++
:       lda     msg
        ldx     msg+1
:       sta     ptr1
        stx     ptr1+1
        jsr     scr_puts
        lda     #SDIV                   ; (coupe un message trop long)
        sta     s_col
        lda     #SCOLS - SDIV
        sta     s_n
        lda     #' '
        jsr     scr_fill
        lda     #1
        sta     s_n
        lda     #G_V
        jsr     scr_fill
        ; "Mem  94%", le signe % en colonne SCOLS - 2
        lda     #SDIV + 2
        sta     s_col
        lda     #<m_mem
        ldx     #>m_mem
        sta     ptr1
        stx     ptr1+1
        jsr     scr_puts
        lda     #'%'                    ; pctbuf : "nnn%", cadre a droite
        sta     pctbuf+3
        lda     #0
        sta     pctbuf+4
        lda     st_pct
        ldx     #' '
        stx     pctbuf
        stx     pctbuf+1
        ldy     #2
@dig:   ldx     #0                      ; A / 10 -> X, reste dans A
:       cmp     #10
        bcc     :+
        sbc     #10
        inx
        bne     :-
:       ora     #'0'
        sta     pctbuf,y
        txa
        beq     :+
        dey
        bpl     @dig
:       lda     #SCOLS - 5
        sta     s_col
        lda     #<pctbuf
        sta     ptr1
        lda     #>pctbuf
        sta     ptr1+1
        jmp     scr_puts

; Cadre du texte : rangees TROW0 - 1 et TROW0 + TROWS, et les couleurs
; de la zone de texte (une boite a pu les changer)
draw_frame:
        lda     #A_FRAME
        sta     s_attr
        lda     #TROW0 - 1
        sta     s_row
        jsr     @hline
        .byte   G_TL, G_TR
        lda     #TROW0 + TROWS
        sta     s_row
        jsr     @hline
        .byte   G_BL, G_BR
        ldx     #TROW0                  ; bord gauche, couleurs du texte
@rows:  stx     s_row
        txa
        pha
        lda     #0
        sta     s_col
        lda     #1
        sta     s_n
        lda     #G_V
        jsr     scr_fill
        jsr     scr_at_row
        ldy     #TCOLS
        lda     #A_TEXT
@col:   sta     (s_cp),y
        dey
        bne     @col
        pla
        tax
        inx
        cpx     #TROW0 + TROWS
        bcc     @rows
        rts
@hline: pla
        sta     ptr4
        pla
        sta     ptr4+1
        lda     #0
        sta     s_col
        lda     #SCOLS
        sta     s_n
        lda     #G_H
        jsr     scr_fill
        lda     #1
        sta     s_n
        ldy     #1
        lda     (ptr4),y
        jsr     scr_fill
        lda     #SCOLS - 1
        sta     s_col
        lda     #1
        sta     s_n
        ldy     #2
        lda     (ptr4),y
        jsr     scr_fill
        clc
        lda     ptr4
        adc     #2
        tax
        lda     ptr4+1
        adc     #0
        pha
        txa
        pha
        rts

; s_cp : couleurs de la rangee s_row, colonne 0
        .import scr_at
scr_at_row:
        lda     #0
        sta     s_col
        jmp     scr_at

; Barre de defilement : rail en trame, pave noir selon la position du
; curseur. Seules les deux cases qui changent sont redessinees, sauf
; apres une boite ou un menu (A = 1).
draw_scroll:
        beq     :+
        lda     #$FF
        sta     thumb
:       lda     thumb
        cmp     #$FF
        bne     @thumb
        lda     #A_SBAR                 ; tout le rail
        sta     s_attr
        lda     #SCOLS - 1
        sta     s_col
        lda     #1
        sta     s_n
        ldx     #TROW0
@rail:  stx     s_row
        lda     #G_SH
        jsr     scr_fill
        ldx     s_row
        inx
        cpx     #TROW0 + TROWS
        bcc     @rail
@thumb: ; k = (cur >> 4) * 20 / ((tlen >> 4) + 1)
        mov16   tw, cur
        ldx     #4
:       lsr     tw+1
        ror     tw
        dex
        bne     :-
        mov16   tw2, tlen
        ldx     #4
:       lsr     tw2+1
        ror     tw2
        dex
        bne     :-
        inc16   tw2
        ; tw = tw * 20
        mov16   tw3, tw
        asl     tw3
        rol     tw3+1
        asl     tw3
        rol     tw3+1                   ; *4
        add16   tw3, tw                 ; *5
        asl     tw3
        rol     tw3+1
        asl     tw3
        rol     tw3+1                   ; *20
        ldx     #0                      ; division par soustractions (k < 21)
@div:   cmp16   tw3, tw2
        bcc     :+
        sub16   tw3, tw2
        inx
        cpx     #TROWS - 1
        bcc     @div
:       cpx     thumb
        beq     @done
        txa
        pha
        lda     #SCOLS - 1
        sta     s_col
        lda     #1
        sta     s_n
        lda     thumb
        cmp     #$FF
        beq     :+
        clc
        adc     #TROW0
        sta     s_row
        lda     #A_SBAR
        sta     s_attr
        lda     #G_SH
        jsr     scr_fill
:       pla
        sta     thumb
        clc
        adc     #TROW0
        sta     s_row
        lda     #A_THUMB
        sta     s_attr
        lda     #' '
        jmp     scr_fill
@done:  rts

; Nom du fichier centre dans le haut du cadre, en negatif. A = 1 : tout
; redessiner.
draw_title:
        sta     tmp5
        ; titre : " nom " ou " * nom " si le texte a ete modifie
        ldx     #0
        lda     #' '
        sta     title_b,x
        inx
        lda     dirty
        beq     :+
        lda     #'*'
        sta     title_b,x
        inx
        lda     #' '
        sta     title_b,x
        inx
:       stx     tmp3                    ; debut du nom
        ldy     #0                      ; apres le ':' de "8:nom"
@colon: lda     fname,y
        beq     @nocol
        iny
        cmp     #':'
        bne     @colon
        jmp     @copy
@nocol: ldy     #0
@copy:  lda     fname,y
        beq     @end
        sta     title_b,x
        inx
        iny
        cpx     #30
        bcc     @copy
@end:   cpx     tmp3
        bne     :+
        ldy     #0                      ; sans nom
@sn:    lda     m_noname,y
        beq     :+
        sta     title_b,x
        inx
        iny
        bne     @sn
:       lda     #' '
        sta     title_b,x
        inx
        lda     #0
        sta     title_b,x
        stx     tmp4                    ; longueur
        ; inchange ?
        lda     tmp5
        bne     @draw
        ldx     #0
@cmp:   lda     title_b,x
        cmp     title_l,x
        bne     @draw
        inx
        cmp     #0
        bne     @cmp
        rts
@draw:  ldx     #0
@sv:    lda     title_b,x
        sta     title_l,x
        beq     :+
        inx
        bne     @sv
:       lda     #A_FRAME
        sta     s_attr
        lda     #TROW0 - 1
        sta     s_row
        lda     #1
        sta     s_col
        lda     #SCOLS - 2
        sta     s_n
        lda     #G_H
        jsr     scr_fill
        lda     #SCOLS
        sec
        sbc     tmp4
        lsr     a
        sta     s_col
        lda     #A_TITLE
        sta     s_attr
        lda     #<title_b
        sta     ptr1
        lda     #>title_b
        sta     ptr1+1
        jmp     scr_puts

; ------------------------------------------------------------ la page
; Le curseur n'est pas dans la page : on deplace top
ensure_visible:
        ld16    cur
        jsr     row_start
        st16    tw                      ; rc
        cmp16   tw, top
        bcs     :+
        mov16   top, tw                 ; au-dessus : il devient la premiere
        rts
:       lda     tw                      ; juste sous la page : une rangee
        cmp     shown_lo+TROWS
        bne     @far
        lda     tw+1
        cmp     shown_hi+TROWS
        bne     @far
        lda     shown_lo+1
        sta     top
        lda     shown_hi+1
        sta     top+1
        rts
@far:   ld16    tw                      ; loin : il devient la derniere
        ldy     #TROWS - 1
        jsr     rows_back
        st16    top
        rts

; Compose tout l'ecran (sert aussi de fond aux menus) puis rallume le
; curseur
render_all:
        jsr     scr_begin
        cmp16   tlen, top
        bcs     :+
        mov16   top, tlen
:       lda     neednorm
        beq     :+
        ld16    top
        jsr     row_start
        st16    top
        lda     #0
        sta     neednorm
:       ; selection a dessiner
        lda     #0
        sta     sel_on
        jsr     has_sel
        bcc     :+
        jsr     sel_ab
        mov16   sel_a, sa
        mov16   sel_b, sb
        inc     sel_on
:       lda     scr_over
        sta     tmp6
        beq     :+
        jsr     draw_frame              ; (et couleurs de la zone de texte)
:       cmp16   cur, top                ; au-dessus de la page : inutile
        bcs     :+                      ; de la dessiner d'abord
        jsr     ensure_visible
:       lda     scr_over
        jsr     render
        jsr     find_cursor
        bcc     @found
        jsr     ensure_visible
        lda     #0
        jsr     render
        jsr     find_cursor
        bcc     @found
        lda     #0
        sta     crow
        sta     ccol
@found: lda     scr_over
        bne     :+
        lda     bar_hot
        cmp     shown_hot
        beq     @nobar
:       lda     bar_hot
        sta     shown_hot
        lda     #$FF
        ldx     bar_hot
        jsr     mnu_bar
@nobar: lda     scr_over
        sta     tmp6
        lda     #0
        sta     scr_over
        lda     tmp6
        jsr     draw_title
        lda     tmp6
        jsr     draw_scroll
        lda     tmp6
        jsr     draw_status
        lda     crow
        clc
        adc     #TROW0
        pha
        lda     ccol
        clc
        adc     #TCOL0
        tax
        pla
        jsr     scr_cursor
        lda     insmode
        jmp     scr_shape

; ============================================================ commandes

; Commande disponible ? (les autres sont grisees dans les menus)
; A = commande -> C = 1 si disponible
cmd_ok:
        cmp     #C_CUT
        beq     @sel
        cmp     #C_COPY
        beq     @sel
        cmp     #C_CLEAR
        beq     @sel
        cmp     #C_PASTE
        beq     @paste
        cmp     #C_UNDO
        beq     @undo
        cmp     #C_REDO
        beq     @redo
        cmp     #C_FINDNEXT
        beq     @find
        cmp     #C_NONE
        beq     @no
@yes:   sec
        rts
@no:    clc
        rts
@sel:   jmp     has_sel
@paste: ldy     #ST_CLIP
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @no
        bne     @yes
@undo:  lda     u_have
        beq     :+
        lda     u_undone
        beq     @yes
:       ldy     #ST_JRN
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @no
        bne     @yes
@redo:  lda     u_have
        beq     :+
        lda     u_undone
        bne     @yes
:       ldy     #ST_RED
        jsr     st_len
        stx     tmp4
        ora     tmp4
        beq     @no
        bne     @yes
@find:  .import findstr
        lda     findstr
        beq     @no
        bne     @yes

; Selectionne [A/X, A/X + Y)
select_at:
        st16    anchor
        sty     tmp1
        clc
        adc     tmp1
        bcc     :+
        inx
:       jmp     set_cur

; ------------------------------------------------------------ handle
handle:
        lda     #0
        sta     u_keep
        lda     k_key
        jsr     mnu_alt                 ; C=+lettre : un menu
        bcc     @menu
        lda     k_key
        jsr     key_cmd
        sta     cmd
        cmp     #C_MENU
        bne     @cmd
        lda     #$FF
@menu:  jsr     mnu_run                 ; A = menu, $FF : la barre
        sta     cmd
        lda     #0
        sta     k_sel
        jsr     render_all
        lda     cmd
        bne     @cmd
        lda     u_run                   ; le groupe de frappe continue
        beq     :+
        lda     #1
        sta     u_keep
:       rts
@cmd:   lda     cmd
        asl     a
        tax
        lda     cmdtab+1,x
        pha
        lda     cmdtab,x
        pha
        rts                             ; -> la commande, puis @after
after:  lda     cmd                     ; Haut/Bas/Pages : la colonne visee
        cmp     #C_UP                   ; reste
        beq     :+
        cmp     #C_DOWN
        beq     :+
        cmp     #C_PGUP
        beq     :+
        cmp     #C_PGDN
        beq     :+
        lda     #$FF
        sta     goal
:       lda     u_keep
        bne     :+
        lda     #R_NONE                 ; le groupe de frappe est clos
        sta     u_run
:       rts

; Table des commandes : adresse - 1 (pour rts), dans l'ordre de ed.inc
.macro  cmdw    addr
        .word   addr - 1
.endmacro
cmdtab: cmdw    c_none
        cmdw    c_left
        cmdw    c_right
        cmdw    c_up
        cmdw    c_down
        cmdw    c_home
        cmdw    c_end
        cmdw    c_pgup
        cmdw    c_pgdn
        cmdw    c_top
        cmdw    c_bottom
        cmdw    c_wleft
        cmdw    c_wright
        cmdw    c_parup
        cmdw    c_pardown
        cmdw    c_bksp
        cmdw    c_del
        cmdw    c_wbksp
        cmdw    c_wdel
        cmdw    c_enter
        cmdw    c_ins
        cmdw    c_esc
        cmdw    c_selall
        cmdw    c_copy
        cmdw    c_cut
        cmdw    c_paste
        cmdw    c_find
        cmdw    c_findnext
        cmdw    c_save
        cmdw    c_open
        cmdw    c_new
        cmdw    c_quit
        cmdw    c_undo
        cmdw    c_redo
        cmdw    c_about
        cmdw    c_saveas
        cmdw    c_replace
        cmdw    c_keys
        cmdw    c_clear
        cmdw    c_none

c_none: lda     k_key
        jsr     printable
        bcc     :+
        lda     k_key
        jsr     type_char
:       jmp     after

c_left: lda     k_sel
        bne     :+
        jsr     has_sel
        bcc     :+
        jsr     sel_ab
        lda     #$FF
        sta     anchor
        sta     anchor+1
        ld16    sa
        jsr     set_cur
        jmp     after
:       ld16    cur
        cmp     #0
        bne     :+
        cpx     #0
        beq     @go
:       sec
        sbc     #1
        bcs     @go
        dex
@go:    jsr     move_to
        jmp     after

c_right:lda     k_sel
        bne     :+
        jsr     has_sel
        bcc     :+
        jsr     sel_ab
        lda     #$FF
        sta     anchor
        sta     anchor+1
        ld16    sb
        jsr     set_cur
        jmp     after
:       ld16    cur
        clc
        adc     #1
        bcc     :+
        inx
:       jsr     move_to
        jmp     after

c_up:   jsr     line_up
        jmp     after
c_down: jsr     line_down
        jmp     after
c_pgup: jsr     page_up
        jmp     after
c_pgdn: jsr     page_down
        jmp     after
c_home: jsr     cur_row
        jsr     move_to
        jmp     after
c_end:  jsr     row_end
        jsr     move_to
        jmp     after
c_top:  lda     #0
        tax
        jsr     move_to
        jmp     after
c_bottom:
        ld16    tlen
        jsr     move_to
        jmp     after
c_wleft:mov16   tw, cur
        jsr     word_left
        ld16    tw
        jsr     move_to
        jmp     after
c_wright:
        mov16   tw, cur
        jsr     word_right
        ld16    tw
        jsr     move_to
        jmp     after
c_parup:jsr     para_up
        jsr     move_to
        jmp     after
c_pardown:
        jsr     para_down
        jsr     move_to
        jmp     after

c_bksp: jsr     has_sel
        bcc     :+
        jsr     del_sel_rec
        jmp     after
:       lda     cur
        ora     cur+1
        beq     :+
        jsr     bksp_char
:       jmp     after

c_del:  jsr     has_sel
        bcc     :+
        jsr     del_sel_rec
        jmp     after
:       cmp16   cur, tlen
        bcs     :+
        jsr     del_char
:       jmp     after

c_clear:jsr     del_sel_rec
        jmp     after

c_wbksp:jsr     has_sel
        bcc     :+
        jsr     del_sel_rec
        jmp     after
:       mov16   tw, cur
        jsr     word_left
        mov16   tw2, cur
        jsr     del_rec
        jmp     after

c_wdel: jsr     has_sel
        bcc     :+
        jsr     del_sel_rec
        jmp     after
:       mov16   tw, cur
        jsr     word_right
        mov16   tw2, tw
        mov16   tw, cur
        jsr     del_rec
        jmp     after

c_enter:lda     #NL
        jsr     type_char
        jmp     after

c_ins:  lda     insmode
        eor     #1
        sta     insmode
        jmp     after

c_esc:  lda     #$FF
        sta     anchor
        sta     anchor+1
        jmp     after

c_selall:
        lda     #0
        sta     anchor
        sta     anchor+1
        ld16    tlen
        jsr     set_cur
        jmp     after

; ------------------------------------------------------------ presse-papiers
; C = 0 si la selection a ete copiee
do_copy:
        jsr     has_sel
        bcs     :+
        lda     #<m_nosel
        ldx     #>m_nosel
        ldy     #0
        jsr     say
        sec
        rts
:       jsr     sel_ab
@try:   mov16   r_a, sa
        mov16   r_n, sb
        sub16   r_n, sa
        ldy     #ST_CLIP
        jsr     st_set
        bcc     @ok
        jsr     hist_yield
        bcc     @try
        lda     #<m_big
        ldx     #>m_big
        ldy     #1
        jsr     say
        sec
@ok:    rts

c_copy: jsr     do_copy
        jmp     after

c_cut:  jsr     do_copy
        bcs     :+
        jsr     del_sel_rec
:       jmp     after

c_paste:ldy     #ST_CLIP
        jsr     st_len
        stx     tmp4
        ora     tmp4
        bne     :+
        jmp     after
:       jsr     has_sel
        lda     #0
        rol     a
        sta     tmp5                    ; il y avait une selection
        beq     @nosel
        jsr     sel_ab
        mov16   tw, sa
        mov16   tw2, sb
        lda     #R_NONE
        jsr     u_begin
        mov16   w1, sa
        mov16   w2, sb
        sub16   w2, sa
        jsr     del_range
        jmp     @ins
@nosel: mov16   tw, cur
        mov16   tw2, cur
        lda     #R_NONE
        jsr     u_begin
@ins:   lda     tmp5
        pha
        ldy     #ST_CLIP
        jsr     ins_store
        st16    r_n
        pla
        sta     tmp5
        lda     r_n
        ora     r_n+1
        bne     :+
        lda     tmp5                    ; rien n'a change
        bne     @done
        jsr     u_forget
        jmp     @done
:       lda     u_have
        beq     @done
@cp:    ldx     #ST_CLIP
        ldy     #ST_UINS
        jsr     st_copy
        bcc     @done
        jsr     hist_yield
        bcc     @cp
        jsr     u_fail
@done:  jmp     after

c_undo: lda     k_sel                   ; Maj : refaire
        jsr     do_undo
        jmp     after
c_redo: lda     #1
        jsr     do_undo
        jmp     after

c_find: lda     #0
        jsr     do_find
        jmp     after
c_findnext:
        lda     #1
        jsr     do_find
        jmp     after
c_replace:
        jsr     do_replace
        jmp     after
c_save: lda     k_sel                   ; Maj : enregistrer sous
        jsr     do_save_cmd
        jmp     after
c_saveas:
        lda     #1
        jsr     do_save_cmd
        jmp     after
c_open: jsr     do_open
        jmp     after
c_new:  jsr     confirm_discard
        bcs     :+
        jsr     buf_reset
        lda     #0
        sta     fname
        jsr     new_doc
:       jmp     after
c_quit: jsr     confirm_discard
        bcs     :+
        lda     #1
        sta     quit
:       jmp     after
c_keys: jsr     keys_box
        jmp     after
c_about:jsr     about_box
        jmp     after

; ============================================================ textes
        .rodata
m_help:  .byte   "C= : Menus", 0
m_mem:   .byte   "Mem", 0
m_noname:.byte   "sans-nom", 0
m_full:  .byte   "Memoire pleine", 0
m_part:  .byte   "Collage partiel : memoire", 0
m_nundo: .byte   "Plus de memoire pour annuler", 0
m_noundo:.byte   "Rien a annuler", 0
m_noredo:.byte   "Rien a refaire", 0
m_undone:.byte   "Modification annulee", 0
m_redone:.byte   "Modification refaite", 0
m_nosel: .byte   "Aucune selection", 0
m_big:   .byte   "Selection trop grande", 0
