;
; scr.s - Ecran : dessin direct dans la memoire video
;
; Les caracteres vont dans la memoire d'ecran ($0400), leurs couleurs
; dans la memoire des couleurs ($D800). On redessine une case avec sa
; nouvelle valeur, sans l'effacer d'abord : une case qui ne change pas
; ne bouge pas a l'ecran.
;
; Les routines de dessin recoivent du PETSCII ; la table p2s le convertit
; en codes d'ecran. Parametres : s_row, s_col (ou), s_n (combien),
; s_attr (attribut : R + couleur), s_h (hauteur d'une boite).
;
; Le curseur est une case inversee, qui clignote pendant l'attente du
; clavier ; sa couleur dit le mode de frappe. Avant de dessiner, on
; l'eteint (scr_begin) ; apres, on le rallume (scr_flush).

        .include "ed.inc"

        .export scr_init, scr_done, scr_at, scr_fill, scr_puts, scr_attr
        .export scr_box, scr_shadow, scr_hot, scr_begin, scr_flush
        .export scr_cursor, scr_shape, scr_blink, scr_over
        .export p2s, rowlo, rowhi, sbar_bg

        .bss

p2s:    .res    256                     ; PETSCII -> code d'ecran
rowlo:  .res    SROWS                   ; adresse de chaque rangee
rowhi:  .res    SROWS
cur_lo: .res    1                       ; case du curseur
cur_hi: .res    1                       ; $FF : cache
cur_on: .res    1
cur_col:.res    1
cur_sav:.res    1                       ; couleur d'origine de la case
blink_t:.res    1
old20:  .res    1
old21:  .res    1
old18:  .res    1
scr_over: .res  1                       ; une boite a ete dessinee
sbar_bg: .res   1                       ; fond de la barre d'etat
rphase:  .res   1                       ; 0 : on attend la barre, 1 : sa fin

        .code

; ------------------------------------------------------------ scr_init
scr_init:
        ; table p2s : les codes de commande ($00-$1F, $80-$9F), qu'un
        ; fichier peut contenir, s'affichent en "?" inverse
        ldx     #0
@p2s:   txa
        cmp     #$20
        bcc     @ctl
        cmp     #$40
        bcc     @same                   ; $20-$3F : identique
        cmp     #$60
        bcc     @m40                    ; $40-$5F : - $40
        cmp     #$80
        bcc     @m20                    ; $60-$7F : - $20
        cmp     #$A0
        bcc     @ctl
        cmp     #$C0
        bcc     @m40                    ; $A0-$BF : - $40
        cmp     #$FF
        bcc     @m80                    ; $C0-$FE : - $80
        lda     #$5E                    ; $FF : pi
        bne     @put
@ctl:   lda     #$3F | $80
        bne     @put
@m20:   sec
        sbc     #$20
        jmp     @put
@m40:   sec
        sbc     #$40
        jmp     @put
@m80:   sec
        sbc     #$80
        jmp     @put
@same:
@put:   sta     p2s,x
        inx
        bne     @p2s

        ; adresses des rangees
        lda     #<VRAM
        sta     w1
        lda     #>VRAM
        sta     w1+1
        ldx     #0
@rows:  lda     w1
        sta     rowlo,x
        lda     w1+1
        sta     rowhi,x
        clc
        lda     w1
        adc     #SCOLS
        sta     w1
        bcc     :+
        inc     w1+1
:       inx
        cpx     #SROWS
        bne     @rows

        lda     VIC+$20
        sta     old20
        lda     VIC+$21
        sta     old21
        lda     VIC+$18
        sta     old18
        lda     #C_BLACK
        sta     VIC+$20                 ; bordure
        lda     #C_BLUE
        sta     VIC+$21                 ; fond
        lda     #$17
        sta     VIC+$18                 ; jeu minuscules/majuscules
        lda     #$80
        sta     $0291                   ; Maj+C= ne change plus de jeu
        lda     #$FF
        sta     cur_hi
        lda     #0
        sta     cur_on
        lda     #CUR_INS
        sta     cur_col
        lda     #1
        sta     scr_over
        ; ecran vide, gris sur bleu
        ldx     #0
@clr:   lda     #$20
        sta     VRAM,x
        sta     VRAM+$100,x
        sta     VRAM+$200,x
        sta     VRAM+$2E8,x
        lda     #A_TEXT
        sta     CRAM,x
        sta     CRAM+$100,x
        sta     CRAM+$200,x
        sta     CRAM+$2E8,x
        inx
        bne     @clr
        lda     #C_CYAN
        sta     sbar_bg
        ; (suite : rast_on)

; ------------------------------------------------------------ la barre
; Le C64 n'a qu'une couleur de fond pour tout l'ecran : des lettres
; blanches sur une barre cyan sont impossibles avec des caracteres en
; negatif (leurs lettres prennent la couleur du fond, le bleu). On change
; donc la couleur du fond le temps de la derniere rangee, avec une
; interruption de balayage (raster) en deux temps :
;
;   ligne RL_BAR : on attend la derniere ligne de la rangee 23, puis la
;                  fin de son trace (bord droit), et le fond prend
;                  sbar_bg. La rangee 24 commence en ligne 243.
;   ligne RL_END : sous l'ecran, le fond redevient bleu ; puis le
;                  traitement habituel du KERNAL (horloge, clavier).
;
; Cette interruption remplace celle du CIA (le KERNAL lit le clavier
; 50 fois par seconde au lieu de 60) : les deux se croiseraient, et la
; barre trembloterait chaque fois que celle du CIA retarderait l'autre.
RL_BAR  = 240
RL_END  = 252
CINV    = $0314

rast_on:
        sei
        lda     #$7F                    ; plus d'interruption du CIA 1
        sta     $DC0D
        lda     $DC0D
        lda     #<rast
        sta     CINV
        lda     #>rast
        sta     CINV+1
        lda     #RL_BAR
        sta     VIC+$12
        lda     VIC+$11                 ; (bit 8 de la ligne a zero)
        and     #$7F
        sta     VIC+$11
        lda     #0
        sta     rphase
        lda     #1
        sta     VIC+$1A                 ; interruption de balayage
        sta     VIC+$19
        cli
        rts

rast_off:
        sei
        lda     #0
        sta     VIC+$1A
        lda     #$0F
        sta     VIC+$19
        lda     #$31
        sta     CINV
        lda     #$EA
        sta     CINV+1
        lda     #$81                    ; le CIA 1 reprend
        sta     $DC0D
        cli
        rts

; Arrivee par le KERNAL ($FF48 : A, X, Y empiles, puis JMP (CINV))
rast:   lda     #$0F
        sta     VIC+$19                 ; acquitte
        lda     rphase
        bne     @end
        ldx     sbar_bg
        lda     #RL_BAR + 2             ; derniere ligne de la rangee 23
@w:     cmp     VIC+$12                 ; 9 cycles par tour
        beq     @on
        bcs     @w
        bcc     @now                    ; deja passee (interruption en retard)
@on:    ldy     #10                     ; vers le bord droit : 5 x 10 - 1
@d:     dey
        bne     @d
@now:   stx     VIC+$21
        inc     rphase
        lda     #RL_END
        sta     VIC+$12
        jmp     $EA81                   ; fin d'interruption du KERNAL
@end:   lda     #C_BLUE
        sta     VIC+$21
        lda     #0
        sta     rphase
        lda     #RL_BAR
        sta     VIC+$12
        jmp     $EA31                   ; horloge, clavier, puis RTI

scr_done:
        jsr     rast_off
        lda     old20
        sta     VIC+$20
        lda     old21
        sta     VIC+$21
        lda     old18
        sta     VIC+$18
        lda     #0
        sta     $0291
        rts

; ------------------------------------------------------------ scr_at
; s_ptr et s_cp : adresses de (s_row, s_col) a l'ecran et en couleurs
scr_at:
        ldx     s_row
        lda     rowlo,x
        clc
        adc     s_col
        sta     s_ptr
        sta     s_cp
        lda     rowhi,x
        adc     #0
        sta     s_ptr+1
        clc
        adc     #>(CRAM - VRAM)
        sta     s_cp+1
        rts

; ------------------------------------------------------------ scr_fill
; A : caractere (PETSCII) ; s_row, s_col, s_n, s_attr
scr_fill:
        pha
        jsr     scr_at
        pla
        tax
        lda     s_n
        beq     @done
        lda     s_attr
        and     #R
        ora     p2s,x
        tax                             ; code d'ecran
        lda     s_col                   ; pas au-dela de la colonne 39
        clc
        adc     s_n
        cmp     #SCOLS + 1
        bcc     :+
        lda     #SCOLS
        sec
        sbc     s_col
        sta     s_n
:       lda     s_attr
        and     #$0F
        ldy     s_n
        dey
@lp:    sta     (s_cp),y
        pha
        txa
        sta     (s_ptr),y
        pla
        dey
        bpl     @lp
@done:  rts

; ------------------------------------------------------------ scr_puts
; ptr1 : chaine (PETSCII, 0 a la fin) ; s_row, s_col, s_attr.
; Rend s_col apres le dernier caractere.
scr_puts:
        jsr     scr_at
        ldy     #0
@lp:    lda     (ptr1),y
        beq     @done
        ldx     s_col
        cpx     #SCOLS
        bcs     @done
        tax
        lda     s_attr
        and     #R
        ora     p2s,x
        sta     (s_ptr),y
        lda     s_attr
        and     #$0F
        sta     (s_cp),y
        inc     s_col
        iny
        bne     @lp
@done:  rts

; ------------------------------------------------------------ scr_hot
; Comme scr_puts, mais '&' precede la lettre d'acces, dessinee avec
; l'attribut s_hot (0 : comme les autres)
scr_hot:
        jsr     scr_at
        ldy     #0                      ; dans la chaine
        ldx     #0                      ; a l'ecran
        stx     tmp6
@lp:    lda     (ptr1),y
        beq     @done
        iny
        sty     tmp5
        ldy     s_attr
        cmp     #'&'
        bne     @put
        ldy     tmp5
        lda     (ptr1),y                ; la lettre
        beq     @done
        iny
        sty     tmp5
        ldy     s_hot
        bne     @put
        ldy     s_attr
@put:   sty     tmp4                    ; attribut de cette case
        tax
        lda     tmp4
        and     #R
        ora     p2s,x
        ldy     tmp6
        sta     (s_ptr),y
        lda     tmp4
        and     #$0F
        sta     (s_cp),y
        inc     tmp6
        inc     s_col
        ldy     tmp5
        lda     s_col
        cmp     #SCOLS
        bcc     @lp
@done:  rts

; ------------------------------------------------------------ scr_attr
; Change l'attribut de s_n cases sans toucher aux caracteres
scr_attr:
        lda     s_n
        beq     @done
        jsr     scr_at
        ldy     #0
@lp:    lda     s_col
        cmp     #SCOLS
        bcs     @done
        lda     (s_ptr),y
        and     #$7F
        sta     tmp1
        lda     s_attr
        and     #R
        ora     tmp1
        sta     (s_ptr),y
        lda     s_attr
        and     #$0F
        sta     (s_cp),y
        inc     s_col
        iny
        cpy     s_n
        bne     @lp
@done:  rts

; ------------------------------------------------------------ scr_box
; Cadre en (s_row, s_col), s_h rangees sur s_n colonnes, interieur vide
scr_box:
        lda     #1
        sta     scr_over
        lda     s_row
        pha
        lda     s_col
        pha
        lda     s_n
        pha
        sta     tmp3                    ; largeur
        ; haut
        jsr     @line
        .byte   G_TL, G_H, G_TR
        ; milieu
        ldx     s_h
        dex
        dex
        stx     tmp2
@mid:   lda     tmp2
        beq     @bot
        inc     s_row
        jsr     @line
        .byte   G_V, ' ', G_V
        dec     tmp2
        jmp     @mid
@bot:   inc     s_row
        jsr     @line
        .byte   G_BL, G_H, G_BR
        pla
        sta     s_n
        pla
        sta     s_col
        pla
        sta     s_row
        rts

; Une rangee du cadre : les 3 octets qui suivent l'appel sont le coin
; gauche, le remplissage et le coin droit
@line:  pla
        sta     ptr4
        pla
        sta     ptr4+1
        lda     #1
        sta     s_n
        ldy     #1
        lda     (ptr4),y                ; gauche
        jsr     scr_fill
        ldy     #2
        lda     (ptr4),y                ; milieu
        inc     s_col
        ldx     tmp3
        dex
        dex
        stx     s_n
        jsr     scr_fill
        lda     s_col                   ; droite
        clc
        adc     tmp3
        sec
        sbc     #2
        sta     s_col
        lda     #1
        sta     s_n
        ldy     #3
        lda     (ptr4),y
        jsr     scr_fill
        lda     s_col                   ; s_col revient au bord gauche
        sec
        sbc     tmp3
        clc
        adc     #1
        sta     s_col
        clc                             ; retour apres les 3 octets
        lda     ptr4
        adc     #3
        tax
        lda     ptr4+1
        adc     #0
        pha
        txa
        pha
        rts

; ------------------------------------------------------------ scr_shadow
; Ombre de la boite (s_row, s_col, s_h, s_n) : une colonne a droite et
; une rangee en dessous, decalees d'une case. s_row, s_col et s_n sont
; rendus intacts.
scr_shadow:
        lda     s_row
        sta     w3                      ; r0
        lda     s_col
        sta     w3+1                    ; c0
        lda     s_n
        sta     w4                      ; largeur
        lda     #A_DSHAD
        sta     s_attr
        ldx     #1                      ; colonne droite, rangees r0+1..r0+h
@col:   txa
        clc
        adc     w3
        cmp     #SROW
        bcs     @row
        sta     s_row
        lda     w3+1
        clc
        adc     w4
        sta     s_col
        lda     #1
        sta     s_n
        txa
        pha
        jsr     scr_attr
        pla
        tax
        inx
        cpx     s_h
        bcc     @col
        beq     @col
@row:   lda     w3                      ; rangee r0+h, colonnes c0+1..c0+w
        clc
        adc     s_h
        cmp     #SROW
        bcs     @done
        sta     s_row
        ldx     w3+1
        inx
        stx     s_col
        lda     w4
        sta     s_n
        jsr     scr_attr
@done:  lda     w3
        sta     s_row
        lda     w3+1
        sta     s_col
        lda     w4
        sta     s_n
        rts

; ------------------------------------------------------------ curseur
; Montre (A = 1) ou cache (A = 0) le curseur
cur_show:
        ldx     cur_hi
        cpx     #$FF
        beq     @done
        cmp     cur_on
        beq     @done
        sta     cur_on
        stx     ptr4+1
        lda     cur_lo
        sta     ptr4
        ldy     #0
        lda     (ptr4),y
        eor     #$80
        sta     (ptr4),y
        lda     ptr4+1
        clc
        adc     #>(CRAM - VRAM)
        sta     ptr4+1
        lda     cur_on
        beq     @off
        lda     (ptr4),y
        sta     cur_sav
        lda     cur_col
        sta     (ptr4),y
        rts
@off:   lda     cur_sav
        sta     (ptr4),y
@done:  rts

scr_begin:
        lda     #0
        jmp     cur_show

scr_flush:
        lda     #1
        jsr     cur_show
        lda     $A2
        sta     blink_t
        rts

; A : rangee (25 et plus : curseur cache), X : colonne
scr_cursor:
        pha
        txa
        pha
        lda     #0
        jsr     cur_show
        pla
        tax
        pla
        cmp     #SROWS
        bcc     :+
        lda     #$FF
        sta     cur_hi
        rts
:       tay
        txa
        clc
        adc     rowlo,y
        sta     cur_lo
        lda     rowhi,y
        adc     #0
        sta     cur_hi
        jmp     scr_flush

; A : 1 insertion, 0 remplacement
scr_shape:
        pha
        lda     #0
        jsr     cur_show
        pla
        tax
        lda     #CUR_INS
        cpx     #0
        bne     :+
        lda     #CUR_OVR
:       sta     cur_col
        jmp     scr_flush

; Clignotement (1/3 s), pendant l'attente du clavier
scr_blink:
        lda     $A2
        sec
        sbc     blink_t
        cmp     #20
        bcc     @done
        lda     $A2
        sta     blink_t
        lda     cur_on
        eor     #1
        jmp     cur_show
@done:  rts
