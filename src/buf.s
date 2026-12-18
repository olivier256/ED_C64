;
; buf.s - Le texte et les reserves
;
; Le texte : un tampon a trou ("gap buffer"), de TXT_START (fin du
; programme, arrondie a la page) a TXT_END ($D000).
;
;       TXT_START .. g0         texte avant le trou
;       g0 .. g1                le trou (place libre)
;       g1 .. TXT_END           texte apres le trou
;
; Le reste d'ED parle en positions (0 a tlen) ; buf.s les traduit en
; adresses. Une adresse "canonique" n'est jamais dans le trou : la
; position g0off (celle du trou) a pour adresse g1, et la fin du texte a
; pour adresse TXT_END.
;
; Les reserves (presse-papiers, journaux d'annulation) vivent dans les
; 12 Ko de RAM caches sous les entrees-sorties et le KERNAL, de $D000 a
; $FFF9. Pour y lire ou y ecrire, on coupe les interruptions et on fait
; disparaitre les ROM et les E/S le temps de la copie (registre $01 a
; $34). Les cinq reserves se suivent sans trou, dans l'ordre CLIP, JRN,
; RED, UDEL, UINS : celle qui grandit a chaque frappe (UINS) est la
; derniere, et l'agrandir ne deplace rien.
;
; Un enregistrement de journal :
;       [ldel:2][lins:2][pos:2][texte supprime][texte insere][total:2]
; L'en-tete permet d'oublier le plus ancien (en bas de la pile), la
; longueur totale a la fin de depiler le plus recent.

        .include "ed.inc"

        .export buf_reset, p2a, buf_at, gap_to, buf_ins1, buf_insn, buf_del
        .export buf_rfind_nl, buf_find_nl, buf_gap, buf_free, buf_grow
        .export copy_fwd, copy_bwd, hi_in, hi_out
        .export st_clear, st_len, st_set, st_putc, st_unputc, st_pushc
        .export st_insert, st_copy, res_free, res_used, st_get
        .export jn_push, jn_pop, jn_drop_oldest
        .export TXT_START, gap_idle
        .import __HICODE_LOAD__

TXT_START = __HICODE_LOAD__

        .bss
slen_lo: .res   5                       ; longueur de chaque reserve
slen_hi: .res   5
hused:   .res   2                       ; total
rec:     .res   8                       ; en-tete d'un enregistrement
s_sav:   .res   1
hs:      .res   2                       ; copies par morceaux
hd:      .res   2
hc:      .res   2
hn:      .res   1


        .code

; ================================================================ copies
; copy_fwd : copie h_cnt octets de h_src vers h_dst, en montant (bon si
; h_dst <= h_src, meme avec recouvrement). copy_bwd : en descendant (bon
; si h_dst >= h_src). Ni l'une ni l'autre ne garde h_src, h_dst, h_cnt.

copy_fwd:
        ldy     #0
        ldx     h_cnt+1
        beq     @rest
@page:  lda     (h_src),y
        sta     (h_dst),y
        iny
        bne     @page
        inc     h_src+1
        inc     h_dst+1
        dex
        bne     @page
@rest:  ldx     h_cnt
        beq     @done
@byte:  lda     (h_src),y
        sta     (h_dst),y
        iny
        dex
        bne     @byte
@done:  rts

copy_bwd:
        lda     h_cnt+1                 ; on part de la fin
        clc
        adc     h_src+1
        sta     h_src+1
        lda     h_cnt+1
        clc
        adc     h_dst+1
        sta     h_dst+1
        ldy     h_cnt                   ; d'abord la page incomplete
        beq     @pages
@byte:  dey
        lda     (h_src),y
        sta     (h_dst),y
        tya
        bne     @byte
@pages: ldx     h_cnt+1
        beq     @done
@page:  dec     h_src+1
        dec     h_dst+1
        ldy     #0
@lp:    dey
        lda     (h_src),y
        sta     (h_dst),y
        tya
        bne     @lp
        dex
        bne     @page
@done:  rts

; ================================================================ texte

buf_reset:
        lda     #<TXT_START
        sta     g0
        lda     #>TXT_START
        sta     g0+1
        lda     #<TXT_END
        sta     g1
        lda     #>TXT_END
        sta     g1+1
        lda     #0
        sta     tlen
        sta     tlen+1
        sta     g0off
        sta     g0off+1
        rts

; A/X : place libre (taille du trou)
buf_free:
        lda     g1
        sec
        sbc     g0
        pha
        lda     g1+1
        sbc     g0+1
        tax
        pla
        rts

; Position A/X -> adresse canonique A/X
p2a:
        cpx     g0off+1
        bne     :+
        cmp     g0off
:       bcs     @after
        clc                             ; avant le trou : TXT_START + pos
        adc     #<TXT_START
        pha
        txa
        adc     #>TXT_START
        tax
        pla
        rts
@after: sec                             ; apres : g1 + (pos - g0off)
        sbc     g0off
        pha
        txa
        sbc     g0off+1
        tax
        pla
        clc
        adc     g1
        pha
        txa
        adc     g1+1
        tax
        pla
        rts

; A/X : position -> A : l'octet du texte a cette position
buf_at:
        jsr     p2a
        sta     ptr4
        stx     ptr4+1
        ldy     #0
        lda     (ptr4),y
        rts

; En attente du clavier : rapproche le trou du curseur, par pas de
; GSTEP octets au plus (moins d'une image). La prochaine frappe le trouve
; deja la, au lieu de deplacer jusqu'a 30 Ko d'un coup (une demi-seconde).
GSTEP   = 768
gap_idle:
        lda     cur
        cmp     g0off
        bne     :+
        lda     cur+1
        cmp     g0off+1
        bne     :+
        rts
:       lda     cur+1                   ; cur > g0off ?
        cmp     g0off+1
        bne     :+
        lda     cur
        cmp     g0off
:       bcc     @left
        clc                             ; vers la droite : g0off + GSTEP
        lda     g0off
        adc     #<GSTEP
        sta     w4
        lda     g0off+1
        adc     #>GSTEP
        sta     w4+1
        cmp     cur+1
        bne     :+
        lda     w4
        cmp     cur
:       bcs     @cur                    ; au-dela du curseur : le curseur
        lda     w4
        ldx     w4+1
        jmp     gap_to
@left:  sec                             ; vers la gauche : g0off - GSTEP
        lda     g0off
        sbc     #<GSTEP
        sta     w4
        lda     g0off+1
        sbc     #>GSTEP
        sta     w4+1
        bcc     @cur                    ; sous zero
        cmp     cur+1
        bne     :+
        lda     w4
        cmp     cur
:       bcc     @cur                    ; en deca du curseur
        lda     w4
        ldx     w4+1
        jmp     gap_to
@cur:   lda     cur
        ldx     cur+1
        ; (suite : gap_to)

; Amene le trou a la position A/X
gap_to:
        sta     w4
        stx     w4+1
        cpx     g0off+1
        bne     :+
        cmp     g0off
:       bne     :+
        rts
:       bcs     @right
        ; vers la gauche : n = g0off - pos octets de [g0-n, g0) a [g1-n, g1)
        lda     g0off
        sec
        sbc     w4
        sta     h_cnt
        lda     g0off+1
        sbc     w4+1
        sta     h_cnt+1
        lda     g0
        sec
        sbc     h_cnt
        sta     h_src
        sta     g0
        lda     g0+1
        sbc     h_cnt+1
        sta     h_src+1
        sta     g0+1
        lda     g1
        sec
        sbc     h_cnt
        sta     h_dst
        sta     g1
        lda     g1+1
        sbc     h_cnt+1
        sta     h_dst+1
        sta     g1+1
        jsr     copy_bwd
        jmp     @set
@right: ; vers la droite : n = pos - g0off octets de [g1, g1+n) a [g0, g0+n)
        lda     w4
        sec
        sbc     g0off
        sta     h_cnt
        lda     w4+1
        sbc     g0off+1
        sta     h_cnt+1
        lda     g1
        sta     h_src
        lda     g1+1
        sta     h_src+1
        lda     g0
        sta     h_dst
        lda     g0+1
        sta     h_dst+1
        clc
        lda     g0
        adc     h_cnt
        sta     g0
        lda     g0+1
        adc     h_cnt+1
        sta     g0+1
        clc
        lda     g1
        adc     h_cnt
        sta     g1
        lda     g1+1
        adc     h_cnt+1
        sta     g1+1
        jsr     copy_fwd
@set:   lda     w4
        sta     g0off
        lda     w4+1
        sta     g0off+1
        rts

; Le trou en fin de texte, pour y lire un fichier : A/X = adresse,
; w1 = taille. buf_grow ajoute ensuite les w2 octets qu'on y a mis.
buf_gap:
        lda     tlen
        ldx     tlen+1
        jsr     gap_to
        jsr     buf_free
        sta     w1
        stx     w1+1
        lda     g0
        ldx     g0+1
        rts

; Insere l'octet A en position w1 ; C = 1 si le texte est plein
buf_ins1:
        pha
        lda     g0
        cmp     g1
        bne     @room
        lda     g0+1
        cmp     g1+1
        bne     @room
        pla
        sec
        rts
@room:  lda     w1
        ldx     w1+1
        jsr     gap_to
        pla
        ldy     #0
        sta     (g0),y
        lda     #1
        sta     w2
        lda     #0
        sta     w2+1
        jmp     buf_grow

; Insere w2 octets pris en ptr1 a la position w1 ; C = 1 si pas la place
buf_insn:
        jsr     buf_free
        cpx     w2+1
        bne     :+
        cmp     w2
:       bcs     :+
        sec
        rts
:       lda     w1
        ldx     w1+1
        jsr     gap_to
        lda     ptr1
        sta     h_src
        lda     ptr1+1
        sta     h_src+1
        lda     g0
        sta     h_dst
        lda     g0+1
        sta     h_dst+1
        lda     w2
        sta     h_cnt
        lda     w2+1
        sta     h_cnt+1
        jsr     copy_fwd
        ; continue
; Les w2 octets ecrits au debut du trou font maintenant partie du texte
buf_grow:
        clc
        lda     g0
        adc     w2
        sta     g0
        lda     g0+1
        adc     w2+1
        sta     g0+1
        clc
        lda     g0off
        adc     w2
        sta     g0off
        lda     g0off+1
        adc     w2+1
        sta     g0off+1
        clc
        lda     tlen
        adc     w2
        sta     tlen
        lda     tlen+1
        adc     w2+1
        sta     tlen+1
        clc
        rts

; Supprime w2 octets a la position w1
buf_del:
        lda     w1
        ldx     w1+1
        jsr     gap_to
        clc
        lda     g1
        adc     w2
        sta     g1
        lda     g1+1
        adc     w2+1
        sta     g1+1
        sec
        lda     tlen
        sbc     w2
        sta     tlen
        lda     tlen+1
        sbc     w2+1
        sta     tlen+1
        rts

; ------------------------------------------------------------ recherches
; Dernier NL avant la position A/X : A/X = sa position, C = 0 ; aucun :
; C = 1. Parcours a reculons, de part et d'autre du trou.
buf_rfind_nl:
        sta     w4
        stx     w4+1
        cpx     g0off+1                 ; pos > g0off : partie apres le trou
        bne     :+
        cmp     g0off
:       beq     @seg1
        bcc     @seg1
        jsr     p2a
        sta     ptr4
        stx     ptr4+1
        lda     g1
        sta     ptr3
        lda     g1+1
        sta     ptr3+1
        jsr     back_nl
        bcs     @seg1
        sec                             ; position = adresse - g1 + g0off
        sbc     g1
        pha
        txa
        sbc     g1+1
        tax
        pla
        clc
        adc     g0off
        pha
        txa
        adc     g0off+1
        tax
        pla
        clc
        rts
@seg1:  lda     w4                      ; avant le trou : de min(pos, g0off)
        ldx     w4+1
        cpx     g0off+1
        bne     :+
        cmp     g0off
:       bcc     :+
        lda     g0off
        ldx     g0off+1
:       clc
        adc     #<TXT_START
        sta     ptr4
        txa
        adc     #>TXT_START
        sta     ptr4+1
        lda     #<TXT_START
        sta     ptr3
        lda     #>TXT_START
        sta     ptr3+1
        jsr     back_nl
        bcs     @none
        sec
        sbc     #<TXT_START
        pha
        txa
        sbc     #>TXT_START
        tax
        pla
        clc
        rts
@none:  lda     #$FF
        tax
        sec
        rts

; Cherche NL a reculons, de ptr4 (exclu) a ptr3 (inclus). Trouve : A/X =
; son adresse, C = 0 ; sinon C = 1. Page par page, avec Y pour indice.
back_nl:
        lda     ptr4+1
        cmp     ptr3+1
        bne     :+
        lda     ptr4
        cmp     ptr3
:       bcc     @none                   ; ptr4 < ptr3 : rien
        beq     @none
        ldy     ptr4
        lda     #0
        sta     ptr4
        sta     tmp6                    ; Y = 0 vaut 256 si tmp6
@top:   lda     ptr4+1
        cmp     ptr3+1
        beq     @last
        tya                             ; page entiere : Y-1 .. 0
        bne     @in
        lda     tmp6
        beq     @np
@in:    dey
        lda     (ptr4),y
        cmp     #NL
        beq     @found
        tya
        bne     @in
@np:    dec     ptr4+1
        ldy     #0
        lda     #1
        sta     tmp6
        jmp     @top
@last:  lda     tmp6                    ; derniere page : Y-1 .. ptr3
        bne     @go
        cpy     ptr3
        beq     @none
        bcc     @none
@go:    lda     #0
        sta     tmp6
        dey
        lda     (ptr4),y
        cmp     #NL
        beq     @found
        jmp     @last
@found: tya
        ldx     ptr4+1
        clc
        rts
@none:  sec
        rts

; Premier NL a partir de la position A/X : A/X = sa position, C = 0 ;
; aucun : C = 1
buf_find_nl:
        sta     w4
        stx     w4+1
@lp:    lda     w4
        cmp     tlen
        lda     w4+1
        sbc     tlen+1
        bcs     @none
        lda     w4
        ldx     w4+1
        jsr     buf_at
        cmp     #NL
        beq     @found
        inc     w4
        bne     @lp
        inc     w4+1
        jmp     @lp
@found: lda     w4
        ldx     w4+1
        clc
        rts
@none:  sec
        rts

; ================================================================ reserves

hi_in:  sei
        lda     #$34                    ; tout en RAM
        sta     $01
        rts

hi_out: lda     #$35                    ; E/S seules : BASIC et KERNAL masques
        sta     $01
        cli
        rts

; Copies entre le texte et les reserves (comme copy_fwd et copy_bwd),
; par morceaux de HCH octets : les interruptions ne sont coupees qu'un
; peu plus de 2000 cycles d'affilee, sinon celle qui colore la barre
; d'etat (scr.s) arriverait trop tard et l'ecran clignoterait.
HCH     = 128

hcopy_fwd:
        jsr     hc_take
@lp:    jsr     hc_chunk
        beq     @done
        lda     hs
        sta     h_src
        lda     hs+1
        sta     h_src+1
        lda     hd
        sta     h_dst
        lda     hd+1
        sta     h_dst+1
        jsr     hc_copy_f
        clc                             ; hs, hd += n
        lda     hs
        adc     hn
        sta     hs
        bcc     :+
        inc     hs+1
:       clc
        lda     hd
        adc     hn
        sta     hd
        bcc     @lp
        inc     hd+1
        bne     @lp
@done:  rts

hcopy_bwd:
        jsr     hc_take
@lp:    jsr     hc_chunk                ; hc diminue d'abord : la fin
        beq     @done
        clc                             ; h_src = hs + hc (le reste)
        lda     hs
        adc     hc
        sta     h_src
        lda     hs+1
        adc     hc+1
        sta     h_src+1
        clc
        lda     hd
        adc     hc
        sta     h_dst
        lda     hd+1
        adc     hc+1
        sta     h_dst+1
        jsr     hc_copy_b
        jmp     @lp
@done:  rts

; Garde les parametres de la copie
hc_take:
        ldx     #5
:       lda     h_src,x
        sta     hs,x
        dex
        bpl     :-
        rts

; Prochain morceau : hn = min(hc, HCH), hc -= hn ; Z = 1 s'il n'y a plus rien
hc_chunk:
        lda     hc+1
        bne     @big
        lda     hc
        beq     @none
        cmp     #HCH
        bcc     :+
@big:   lda     #HCH
:       sta     hn
        sec
        lda     hc
        sbc     hn
        sta     hc
        bcs     :+
        dec     hc+1
:       lda     #1                      ; Z = 0
@none:  rts

hc_copy_f:
        jsr     hc_n
        jsr     hi_in
        jsr     copy_fwd
        jmp     hi_out
hc_copy_b:
        jsr     hc_n
        jsr     hi_in
        jsr     copy_bwd
        jmp     hi_out
hc_n:   lda     hn
        sta     h_cnt
        lda     #0
        sta     h_cnt+1
        rts

; A/X : longueur de la reserve Y
st_len:
        lda     slen_lo,y
        ldx     slen_hi,y
        rts

; w3 : adresse du debut de la reserve Y (Y garde)
sbeg:
        lda     #<RES_BEG
        sta     w3
        lda     #>RES_BEG
        sta     w3+1
        ldx     #0
@lp:    stx     tmp6
        cpy     tmp6
        beq     @done
        clc
        lda     w3
        adc     slen_lo,x
        sta     w3
        lda     w3+1
        adc     slen_hi,x
        sta     w3+1
        inx
        bne     @lp
@done:  rts

; A/X : place libre dans les reserves
res_free:
        lda     #<(RES_END - RES_BEG)
        sec
        sbc     hused
        pha
        lda     #>(RES_END - RES_BEG)
        sbc     hused+1
        tax
        pla
        rts

res_used:
        lda     hused
        ldx     hused+1
        rts

; Ouvre w1 octets a la position w2 (decalage) de la reserve Y ;
; C = 1 si pas la place. Rend w3 = adresse de l'ouverture ; Y garde.
s_open:
        sty     s_sav
        jsr     res_free
        cpx     w1+1
        bne     :+
        cmp     w1
:       bcs     :+
        ldy     s_sav
        sec
        rts
:       ldy     s_sav
        jsr     sbeg
        clc                             ; adresse = debut + decalage
        lda     w3
        adc     w2
        sta     w3
        sta     h_src
        lda     w3+1
        adc     w2+1
        sta     w3+1
        sta     h_src+1
        clc                             ; destination : + w1
        lda     h_src
        adc     w1
        sta     h_dst
        lda     h_src+1
        adc     w1+1
        sta     h_dst+1
        clc                             ; combien : RES_BEG + hused - adresse
        lda     #<RES_BEG
        adc     hused
        sta     h_cnt
        lda     #>RES_BEG
        adc     hused+1
        sta     h_cnt+1
        sec
        lda     h_cnt
        sbc     w3
        sta     h_cnt
        lda     h_cnt+1
        sbc     w3+1
        sta     h_cnt+1
        jsr     hcopy_bwd
        ldy     s_sav
        clc
        lda     slen_lo,y
        adc     w1
        sta     slen_lo,y
        lda     slen_hi,y
        adc     w1+1
        sta     slen_hi,y
        clc
        lda     hused
        adc     w1
        sta     hused
        lda     hused+1
        adc     w1+1
        sta     hused+1
        clc
        rts

; Ferme w1 octets a la position w2 (decalage) de la reserve Y ; Y garde
s_close:
        sty     s_sav
        jsr     sbeg
        clc
        lda     w3
        adc     w2
        sta     h_dst
        lda     w3+1
        adc     w2+1
        sta     h_dst+1
        clc
        lda     h_dst
        adc     w1
        sta     h_src
        lda     h_dst+1
        adc     w1+1
        sta     h_src+1
        clc                             ; combien : RES_BEG + hused - source
        lda     #<RES_BEG
        adc     hused
        sta     h_cnt
        lda     #>RES_BEG
        adc     hused+1
        sta     h_cnt+1
        sec
        lda     h_cnt
        sbc     h_src
        sta     h_cnt
        lda     h_cnt+1
        sbc     h_src+1
        sta     h_cnt+1
        jsr     hcopy_fwd
        ldy     s_sav
        sec
        lda     slen_lo,y
        sbc     w1
        sta     slen_lo,y
        lda     slen_hi,y
        sbc     w1+1
        sta     slen_hi,y
        sec
        lda     hused
        sbc     w1
        sta     hused
        lda     hused+1
        sbc     w1+1
        sta     hused+1
        rts

; Vide la reserve Y (Y garde)
st_clear:
        lda     slen_lo,y
        ora     slen_hi,y
        beq     @done
        lda     slen_lo,y
        sta     w1
        lda     slen_hi,y
        sta     w1+1
        lda     #0
        sta     w2
        sta     w2+1
        jmp     s_close
@done:  rts

; La reserve Y recoit une copie du texte [r_a, r_a + r_n) ; C = 1 si pas
; la place
st_set:
        jsr     st_clear
        lda     r_n
        sta     w1
        lda     r_n+1
        sta     w1+1
        lda     #0
        sta     w2
        sta     w2+1
        jsr     s_open
        bcc     :+
        rts
:       ; copie par morceaux contigus du texte
        lda     r_a
        sta     w4
        lda     r_a+1
        sta     w4+1
        lda     r_n
        sta     w2
        lda     r_n+1
        sta     w2+1
@seg:   lda     w2
        ora     w2+1
        beq     @ok
        lda     w4                      ; source
        ldx     w4+1
        jsr     p2a
        sta     h_src
        stx     h_src+1
        ; contigu : g0off - pos si pos < g0off, sinon tlen - pos
        lda     w4
        cmp     g0off
        lda     w4+1
        sbc     g0off+1
        bcs     @after
        lda     g0off
        sec
        sbc     w4
        sta     h_cnt
        lda     g0off+1
        sbc     w4+1
        sta     h_cnt+1
        jmp     @min
@after: lda     tlen
        sec
        sbc     w4
        sta     h_cnt
        lda     tlen+1
        sbc     w4+1
        sta     h_cnt+1
@min:   lda     h_cnt                   ; au plus ce qui reste
        cmp     w2
        lda     h_cnt+1
        sbc     w2+1
        bcc     :+
        lda     w2
        sta     h_cnt
        lda     w2+1
        sta     h_cnt+1
:       lda     w3
        sta     h_dst
        lda     w3+1
        sta     h_dst+1
        clc                             ; on avance de h_cnt partout
        lda     w3
        adc     h_cnt
        sta     w3
        lda     w3+1
        adc     h_cnt+1
        sta     w3+1
        clc
        lda     w4
        adc     h_cnt
        sta     w4
        lda     w4+1
        adc     h_cnt+1
        sta     w4+1
        sec
        lda     w2
        sbc     h_cnt
        sta     w2
        lda     w2+1
        sbc     h_cnt+1
        sta     w2+1
        jsr     hcopy_fwd
        jmp     @seg
@ok:    clc
        rts

; Ajoute l'octet A a la fin de la reserve Y ; C = 1 si pas la place
st_putc:
        pha
        lda     #1
        sta     w1
        lda     #0
        sta     w1+1
        lda     slen_lo,y
        sta     w2
        lda     slen_hi,y
        sta     w2+1
put1:   jsr     s_open
        pla
        bcs     @done
        tax
        jsr     hi_in
        txa
        ldx     #0
        sta     (w3,x)
        jsr     hi_out
        clc
@done:  rts

; Met l'octet A au debut de la reserve Y ; C = 1 si pas la place
st_pushc:
        pha
        lda     #1
        sta     w1
        lda     #0
        sta     w1+1
        sta     w2
        sta     w2+1
        jmp     put1

; Retire le dernier octet de la reserve Y
st_unputc:
        lda     slen_lo,y
        ora     slen_hi,y
        beq     @done
        lda     #1
        sta     w1
        lda     #0
        sta     w1+1
        sec
        lda     slen_lo,y
        sbc     #1
        sta     w2
        lda     slen_hi,y
        sbc     #0
        sta     w2+1
        jmp     s_close
@done:  rts

; A : l'octet r_a de la reserve Y
st_get:
        jsr     sbeg
        clc
        lda     w3
        adc     r_a
        sta     w3
        lda     w3+1
        adc     r_a+1
        sta     w3+1
        jsr     hi_in
        ldx     #0
        lda     (w3,x)
        tax
        jsr     hi_out
        txa
        rts

; Insere la reserve Y dans le texte a la position r_a ; A/X = nombre
; d'octets inseres (moins que la reserve si le texte est plein)
st_insert:
        sty     s_sav
        lda     slen_lo,y
        sta     w2
        lda     slen_hi,y
        sta     w2+1
        jsr     buf_free                ; au plus la place libre
        cpx     w2+1
        bne     :+
        cmp     w2
:       bcs     :+
        sta     w2
        stx     w2+1
:       lda     w2
        ora     w2+1
        beq     @none
        lda     r_a
        ldx     r_a+1
        jsr     gap_to
        ldy     s_sav
        jsr     sbeg
        lda     w3
        sta     h_src
        lda     w3+1
        sta     h_src+1
        lda     g0
        sta     h_dst
        lda     g0+1
        sta     h_dst+1
        lda     w2
        sta     h_cnt
        lda     w2+1
        sta     h_cnt+1
        jsr     hcopy_fwd
        jsr     buf_grow
        lda     w2
        ldx     w2+1
        rts
@none:  lda     #0
        tax
        rts

; La reserve Y recoit les r_n premiers octets de la reserve X (X avant Y) ;
; C = 1 si pas la place
st_copy:
        stx     tmp4
        jsr     st_clear
        lda     r_n
        sta     w1
        lda     r_n+1
        sta     w1+1
        lda     #0
        sta     w2
        sta     w2+1
        jsr     s_open
        bcs     @done
        lda     w3
        sta     h_dst
        lda     w3+1
        sta     h_dst+1
        ldy     tmp4
        jsr     sbeg
        lda     w3
        sta     h_src
        lda     w3+1
        sta     h_src+1
        lda     r_n
        sta     h_cnt
        lda     r_n+1
        sta     h_cnt+1
        jsr     hcopy_fwd
        clc
@done:  rts

; ------------------------------------------------------------ journaux

; Lit (sous la ROM) les n = X octets en w3 dans rec
hread:  stx     tmp4
        jsr     hi_in
        ldy     #0
@lp:    lda     (w3),y
        sta     rec,y
        iny
        cpy     tmp4
        bne     @lp
        jmp     hi_out

; Ecrit les X premiers octets de rec en w3 (sous la ROM)
hwrite: stx     tmp4
        jsr     hi_in
        ldy     #0
@lp:    lda     rec,y
        sta     (w3),y
        iny
        cpy     tmp4
        bne     @lp
        jmp     hi_out

; Empile UDEL et UINS, avec la position r_a, dans le journal Y ;
; C = 1 si pas la place (rien n'a change alors)
jn_push:
        sty     tmp3
        lda     slen_lo+ST_UDEL         ; rec : ldel, lins, pos
        sta     rec
        lda     slen_hi+ST_UDEL
        sta     rec+1
        lda     slen_lo+ST_UINS
        sta     rec+2
        lda     slen_hi+ST_UINS
        sta     rec+3
        lda     r_a
        sta     rec+4
        lda     r_a+1
        sta     rec+5
        clc                             ; total = 8 + ldel + lins
        lda     rec
        adc     rec+2
        sta     r_n
        lda     rec+1
        adc     rec+3
        sta     r_n+1
        clc
        lda     r_n
        adc     #8
        sta     w1
        sta     rec+6
        lda     r_n+1
        adc     #0
        sta     w1+1
        sta     rec+7
        lda     slen_lo,y
        sta     w2
        lda     slen_hi,y
        sta     w2+1
        jsr     s_open
        bcs     @done
        ldx     #6                      ; en-tete
        jsr     hwrite
        lda     w3
        pha
        lda     w3+1
        pha
        ldy     #ST_UDEL                ; textes (UDEL et UINS se suivent)
        jsr     sbeg
        lda     w3
        sta     h_src
        lda     w3+1
        sta     h_src+1
        pla
        sta     w3+1
        pla
        sta     w3
        clc
        lda     w3
        adc     #6
        sta     h_dst
        lda     w3+1
        adc     #0
        sta     h_dst+1
        lda     r_n
        sta     h_cnt
        lda     r_n+1
        sta     h_cnt+1
        jsr     hcopy_fwd
        clc                             ; total, a la fin
        lda     w3
        adc     #6
        sta     w3
        lda     w3+1
        adc     #0
        sta     w3+1
        clc
        lda     w3
        adc     r_n
        sta     w3
        lda     w3+1
        adc     r_n+1
        sta     w3+1
        lda     rec+6
        sta     rec
        lda     rec+7
        sta     rec+1
        ldx     #2
        jsr     hwrite
        ldy     #ST_UINS
        jsr     st_clear
        ldy     #ST_UDEL
        jsr     st_clear
        ldy     tmp3
        clc
@done:  rts

; Depile le plus recent du journal Y dans UDEL et UINS ; r_a = sa
; position. C = 1 si vide ou pas la place.
jn_pop:
        lda     slen_lo,y
        ora     slen_hi,y
        bne     :+
        sec
        rts
:       sty     tmp3
        ldy     #ST_UINS
        jsr     st_clear
        ldy     #ST_UDEL
        jsr     st_clear
        ldy     tmp3
        jsr     sbeg                    ; fin du journal - 2 : total
        clc
        lda     w3
        adc     slen_lo,y
        sta     w3
        lda     w3+1
        adc     slen_hi,y
        sta     w3+1
        sec
        lda     w3
        sbc     #2
        sta     w3
        lda     w3+1
        sbc     #0
        sta     w3+1
        ldx     #2
        jsr     hread
        clc                             ; debut de l'enregistrement
        lda     w3
        adc     #2
        sta     w3
        lda     w3+1
        adc     #0
        sta     w3+1
        sec
        lda     w3
        sbc     rec
        sta     w3
        lda     w3+1
        sbc     rec+1
        sta     w3+1
        lda     rec
        sta     rec+6                   ; garde le total
        lda     rec+1
        sta     rec+7
        ldx     #6
        jsr     hread                   ; ldel, lins, pos
        lda     w3
        pha
        lda     w3+1
        pha
        clc                             ; UDEL recoit ldel + lins octets
        lda     rec
        adc     rec+2
        sta     w1
        sta     r_n
        lda     rec+1
        adc     rec+3
        sta     w1+1
        sta     r_n+1
        lda     #0
        sta     w2
        sta     w2+1
        ldy     #ST_UDEL
        jsr     s_open
        pla
        sta     h_src+1
        pla
        sta     h_src
        bcs     @full
        lda     w3
        sta     h_dst
        lda     w3+1
        sta     h_dst+1
        clc
        lda     h_src
        adc     #6
        sta     h_src
        lda     h_src+1
        adc     #0
        sta     h_src+1
        lda     r_n
        sta     h_cnt
        lda     r_n+1
        sta     h_cnt+1
        jsr     hcopy_fwd
        lda     rec                     ; coupe en deux : UDEL, UINS
        sta     slen_lo+ST_UDEL
        lda     rec+1
        sta     slen_hi+ST_UDEL
        lda     rec+2
        sta     slen_lo+ST_UINS
        lda     rec+3
        sta     slen_hi+ST_UINS
        lda     rec+4
        sta     r_a
        lda     rec+5
        sta     r_a+1
        ldy     tmp3                    ; retire l'enregistrement du journal
        lda     rec+6
        sta     w1
        lda     rec+7
        sta     w1+1
        sec
        lda     slen_lo,y
        sbc     w1
        sta     w2
        lda     slen_hi,y
        sbc     w1+1
        sta     w2+1
        jsr     s_close
        clc
        rts
@full:  ldy     tmp3
        sec
        rts

; Oublie le plus ancien enregistrement du journal Y ; C = 1 s'il est vide
jn_drop_oldest:
        lda     slen_lo,y
        ora     slen_hi,y
        bne     :+
        sec
        rts
:       sty     tmp3
        jsr     sbeg
        ldx     #4
        jsr     hread
        clc
        lda     rec
        adc     rec+2
        sta     w1
        lda     rec+1
        adc     rec+3
        sta     w1+1
        clc
        lda     w1
        adc     #8
        sta     w1
        lda     w1+1
        adc     #0
        sta     w1+1
        lda     #0
        sta     w2
        sta     w2+1
        ldy     tmp3
        jsr     s_close
        clc
        rts
