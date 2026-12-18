;
; fio.s - Chargement et enregistrement verifie, sur disquette
;
; Un nom complet est "lecteur:nom" ("8:lettre"). Les fichiers sont des
; fichiers sequentiels (SEQ) en PETSCII ; RETURN termine un paragraphe.
;
; Enregistrement sur, comme sous DOS :
;   1. le texte est ecrit dans un fichier temporaire, ED-TMP ;
;   2. ED-TMP est relu et compare octet par octet au texte en memoire ;
;   3. seulement alors l'ancien fichier est supprime (S0:) et ED-TMP
;      prend son nom (R0:).
; Si l'ecriture ou la relecture echoue, l'original n'a pas ete touche.
;
; Le canal de commande (15) du lecteur recoit les commandes et donne
; l'etat apres chaque operation : "00, OK,00,00", "62,FILE NOT
; FOUND,00,00"... Un code de 20 ou plus est une erreur. Il reste ouvert
; pendant toute une operation : le fermer fermerait aussi les fichiers
; ouverts sur le meme lecteur.

        .include "ed.inc"
        .import kern

        .export fio_load, fio_save, fio_exists, fio_split, fio_status
        .export fio_msg, f_dev, f_name, present, k_open, k_close, status
        .export cmd_open
        .import buf_reset, buf_gap, buf_grow, buf_at, p2a

FIO_OK     = 0
FIO_NOFILE = 1
FIO_NOMEM  = 2
FIO_ERR    = 3
FIO_VERIFY = 4
        .exportzp FIO_OK, FIO_NOFILE, FIO_NOMEM, FIO_ERR, FIO_VERIFY

LFN     = 2                             ; fichier de donnees
CMD     = 15                            ; canal de commande

SETLFS  = $FFBA
SETNAM  = $FFBD
OPEN    = $FFC0
CLOSE   = $FFC3
CHKIN   = $FFC6
CHKOUT  = $FFC9
CLRCHN  = $FFCC
CHRIN   = $FFCF
CHROUT  = $FFD2
READST  = $FFB7
LISTEN  = $FFB1
SECOND  = $FF93
UNLSN   = $FFAE
ST      = $90

        .bss
fio_msg: .res   44                      ; dernier message du lecteur
f_dev:   .res   1                       ; lecteur
f_name:  .res   NAMELEN                 ; nom seul
f_buf:   .res   40                      ; nom avec ",s,r", commandes
f_res:   .res   1
f_cnt:   .res   2
f_pos:   .res   2
f_ok:    .res   1
        .segment "HICODE"
; ------------------------------------------------------------ noms
; ptr1 : "8:nom" -> f_dev = 8, f_name = "nom" (sans lecteur : 8)
fio_split:
        lda     #0
        sta     f_dev
        ldy     #0
@find:  lda     (ptr1),y                ; y a-t-il un ':' ?
        beq     @nodev
        cmp     #':'
        beq     @dev
        iny
        bne     @find
@nodev: lda     #8
        sta     f_dev
        ldy     #0
        jmp     @copy
@dev:   sty     tmp1
        ldy     #0
@num:   cpy     tmp1
        beq     @nd
        lda     (ptr1),y
        sec
        sbc     #'0'
        cmp     #10
        bcs     :+
        pha
        lda     f_dev                   ; f_dev = f_dev * 10 + chiffre
        asl     a
        sta     tmp2
        asl     a
        asl     a
        clc
        adc     tmp2
        sta     f_dev
        pla
        clc
        adc     f_dev
        sta     f_dev
:       iny
        bne     @num
@nd:    iny                             ; apres le ':'
        lda     f_dev
        bne     @copy
        lda     #8
        sta     f_dev
@copy:  ldx     #0
:       lda     (ptr1),y
        sta     f_name,x
        beq     :+
        iny
        inx
        cpx     #NAMELEN - 1
        bcc     :-
        lda     #0
        sta     f_name,x
:       rts

; ------------------------------------------------------------ KERNAL
; Ouvre le fichier A (numero logique) sur f_dev, adresse secondaire Y,
; nom f_buf de X octets ; C = 1 si erreur
k_open: pha
        txa
        ldx     #<f_buf
        ldy     #>f_buf
        kjsr     SETNAM
        pla
        pha
        ldx     f_dev
        tay
        cmp     #CMD
        beq     :+
        ldy     #2
:       pla
        kjsr     SETLFS
        kjsr    OPEN
        rts

k_close:kjsr    CLOSE
        rts

; Le lecteur f_dev est-il branche ? On l'appelle sur le bus (LISTEN) et
; on regarde s'il repond (bit 7 de l'etat ST). Lire le canal de commande
; d'un lecteur absent pourrait bloquer le KERNAL, qui attendrait une
; reponse qui ne viendra jamais. C = 0 : present.
present:
        lda     #0
        sta     ST
        lda     f_dev
        kjsr     LISTEN
        lda     #$6F                    ; canal 15
        kjsr     SECOND
        kjsr     UNLSN
        lda     ST
        asl     a                       ; bit 7 -> C
        rts

; Ouvre le canal de commande ; C = 1 si le lecteur ne repond pas
cmd_open:
        jsr     present
        bcs     @absent
        lda     #CMD
        ldx     #0
        jsr     k_open
        bcc     @ok
        lda     #CMD
        kjsr     CLOSE
@absent:ldx     #0
:       lda     m_absent,x
        sta     fio_msg,x
        beq     :+
        inx
        bne     :-
:       sec
@ok:    rts

; Lit l'etat sur le canal de commande ouvert : A = code (0 : bon), $FF
; si rien ne vient. Le message complet est garde dans fio_msg.
status:
        ldx     #CMD
        kjsr     CHKIN
        bcs     @none
        ldy     #0
@lp:    kjsr     CHRIN
        cmp     #13
        beq     @end
        sta     fio_msg,y
        iny
        lda     ST
        bne     @end
        cpy     #40
        bcc     @lp
@end:   lda     #0
        sta     fio_msg,y
        kjsr     CLRCHN
        lda     fio_msg
        sec
        sbc     #'0'
        cmp     #10
        bcs     @none
        asl     a                       ; dizaines * 10
        sta     tmp1
        asl     a
        asl     a
        clc
        adc     tmp1
        sta     tmp1
        lda     fio_msg+1
        sec
        sbc     #'0'
        clc
        adc     tmp1
        rts
@none:  kjsr     CLRCHN
        lda     #$FF
        rts

; Etat du lecteur f_dev, canal de commande ouvert puis referme -> A
fio_status:
        jsr     cmd_open
        bcc     :+
        lda     #$FF
        rts
:       jsr     status
        pha
        lda     #CMD
        kjsr     CLOSE
        pla
        rts

; Envoie au lecteur la commande f_buf (X octets), canal ouvert ; A = etat
dos_cmd:stx     tmp3
        ldx     #CMD
        kjsr     CHKOUT
        ldy     #0
:       cpy     tmp3
        beq     :+
        lda     f_buf,y
        kjsr     CHROUT
        iny
        bne     :-
:       kjsr     CLRCHN
        jmp     status

; f_buf = chaine A/X (0 a la fin) suivie de f_name ; X = longueur
cat_name:
        sta     ptr2
        stx     ptr2+1
        ldy     #0
        ldx     #0
:       lda     (ptr2),y
        beq     :+
        sta     f_buf,x
        inx
        iny
        bne     :-
:       ldy     #0
:       lda     f_name,y
        beq     :+
        sta     f_buf,x
        inx
        iny
        bne     :-
:       rts

; Supprime le fichier f_name (canal ouvert)
scratch:lda     #<s_scr
        ldx     #>s_scr
        jsr     cat_name
        jmp     dos_cmd

; Ouvre f_name en lecture (A = 'r') ou en ecriture ('w'), canal de
; commande deja ouvert ; A = etat (le fichier est referme si erreur)
open_seq:
        pha
        ldx     #0
:       lda     f_name,x
        beq     :+
        sta     f_buf,x
        inx
        bne     :-
:       lda     #','
        sta     f_buf,x
        inx
        lda     #'s'
        sta     f_buf,x
        inx
        lda     #','
        sta     f_buf,x
        inx
        pla
        sta     f_buf,x
        inx
        lda     #LFN
        jsr     k_open
        bcs     @err
        jsr     status
        cmp     #20
        bcc     @ok
        pha
        lda     #LFN
        kjsr     CLOSE
        pla
@ok:    rts
@err:   lda     #LFN
        kjsr     CLOSE
        lda     #$FF
        rts

; ptr1 : nom complet -> C = 0 s'il existe (meme s'il n'est pas un SEQ)
fio_exists:
        jsr     fio_split
        lda     f_name
        beq     @no
        jsr     cmd_open
        bcs     @no
        lda     #'r'
        jsr     open_seq
        sta     f_res
        cmp     #20
        bcs     :+
        lda     #LFN
        kjsr     CLOSE
:       lda     #CMD
        kjsr     CLOSE
        lda     f_res
        cmp     #20
        bcc     @yes
        cmp     #64                     ; existe, mais n'est pas un SEQ
        beq     @yes
@no:    sec
        rts
@yes:   clc
        rts

; ------------------------------------------------------------ chargement
; ptr1 : nom complet -> A = FIO_*
fio_load:
        jsr     fio_split
        jsr     cmd_open
        bcc     :+
        lda     #FIO_ERR
        rts
:       lda     #'r'
        jsr     open_seq
        cmp     #20
        bcc     @open
        sta     f_res
        lda     #CMD
        kjsr     CLOSE
        lda     #FIO_NOFILE
        ldx     f_res
        cpx     #62
        beq     :+
        lda     #FIO_ERR
:       rts
@open:  jsr     buf_reset
        jsr     buf_gap                 ; A/X = ou lire, w1 = place
        sta     ptr1
        stx     ptr1+1
        lda     #FIO_OK
        sta     f_res
        lda     #0
        sta     f_cnt
        sta     f_cnt+1
        ldx     #LFN
        kjsr     CHKIN
        bcs     @rerr
@lp:    lda     ST                      ; fin du fichier ?
        bne     @eof
        lda     f_cnt                   ; plein ?
        cmp     w1
        bne     :+
        lda     f_cnt+1
        cmp     w1+1
        beq     @full
:       kjsr     CHRIN
        ldx     ST
        cpx     #$40                    ; fin, ou erreur sans octet
        beq     :+
        cpx     #0
        bne     @rerr
:       ldy     #0
        sta     (ptr1),y
        inc     ptr1
        bne     :+
        inc     ptr1+1
:       inc     f_cnt
        bne     @lp
        inc     f_cnt+1
        jmp     @lp
@full:  kjsr     CHRIN                   ; reste-t-il quelque chose ?
        lda     ST
        bne     @eof
        lda     #FIO_NOMEM
        sta     f_res
        jmp     @eof
@rerr:  lda     #FIO_ERR
        sta     f_res
@eof:   kjsr     CLRCHN
        lda     f_cnt
        sta     w2
        lda     f_cnt+1
        sta     w2+1
        jsr     buf_grow
        lda     #LFN
        kjsr     CLOSE
        lda     f_res
        bne     :+
        jsr     status
        cmp     #20
        bcc     :+
        lda     #FIO_ERR
        sta     f_res
:       lda     #CMD
        kjsr     CLOSE
        lda     f_res
        rts

; ------------------------------------------------------------ enregistrement
; ptr1 : nom complet -> A = FIO_*
fio_save:
        jsr     fio_split
        jsr     cmd_open
        bcc     :+
        lda     #FIO_ERR
        rts
:       jsr     write_tmp
        bcc     @verify
        lda     #FIO_ERR
        sta     f_res
        jmp     @clean
@verify:jsr     verify_tmp
        bcc     @swap
        lda     #FIO_VERIFY
        sta     f_res
@clean: jsr     tmp_name                ; supprime ED-TMP
        jsr     scratch
        jsr     name_back
        jmp     @done
@swap:  lda     #FIO_OK
        sta     f_res
        jsr     scratch                 ; l'original, s'il existe
        lda     #<s_ren                 ; "r0:nom=ed-tmp"
        ldx     #>s_ren
        jsr     cat_name
        ldy     #0
:       lda     s_tmpeq,y
        beq     :+
        sta     f_buf,x
        inx
        iny
        bne     :-
:       jsr     dos_cmd
        cmp     #20
        bcc     @done
        lda     #FIO_ERR
        sta     f_res
@done:  lda     #CMD
        kjsr     CLOSE
        lda     f_res
        rts

; f_name <-> "ed-tmp" (le nom de l'utilisateur est garde dans f_buf+20)
tmp_name:
        ldx     #NAMELEN - 1
:       lda     f_name,x
        sta     f_save,x
        dex
        bpl     :-
        ldx     #0
:       lda     s_tmp,x
        sta     f_name,x
        beq     :+
        inx
        bne     :-
:       rts
name_back:
        ldx     #NAMELEN - 1
:       lda     f_save,x
        sta     f_name,x
        dex
        bpl     :-
        rts

; Ecrit tout le texte dans ED-TMP ; C = 0 si le lecteur dit OK
write_tmp:
        jsr     tmp_name
        jsr     scratch                 ; un reste d'une fois precedente
        lda     #'w'
        jsr     open_seq
        pha
        jsr     name_back
        pla
        cmp     #0
        beq     :+
        sec
        rts
:       ldx     #LFN
        kjsr     CHKOUT
        bcs     @err
        lda     #0
        sta     f_pos
        sta     f_pos+1
@lp:    lda     f_pos
        cmp     tlen
        lda     f_pos+1
        sbc     tlen+1
        bcs     @end
        lda     f_pos
        ldx     f_pos+1
        jsr     buf_at
        kjsr     CHROUT
        lda     ST
        bne     @err
        inc     f_pos
        bne     @lp
        inc     f_pos+1
        jmp     @lp
@end:   kjsr     CLRCHN
        lda     #LFN
        kjsr     CLOSE
        jsr     status
        cmp     #20
        rts                             ; C = 1 si erreur
@err:   kjsr     CLRCHN
        lda     #LFN
        kjsr     CLOSE
        sec
        rts

; Relit ED-TMP et le compare au texte ; C = 0 s'il est identique
verify_tmp:
        jsr     tmp_name
        lda     #'r'
        jsr     open_seq
        pha
        jsr     name_back
        pla
        cmp     #0
        beq     :+
        sec
        rts
:       ldx     #LFN
        kjsr     CHKIN
        bcs     @bad
        lda     #0
        sta     f_pos
        sta     f_pos+1
        lda     #1
        sta     f_ok
@lp:    lda     ST
        bne     @end
        kjsr     CHRIN
        sta     tmp1
        lda     ST
        and     #$BF                    ; erreur (autre que la fin)
        bne     @bad
        lda     f_pos                   ; plus long que le texte ?
        cmp     tlen
        lda     f_pos+1
        sbc     tlen+1
        bcs     @bad
        lda     f_pos
        ldx     f_pos+1
        jsr     buf_at
        cmp     tmp1
        bne     @bad
        inc     f_pos
        bne     @lp
        inc     f_pos+1
        jmp     @lp
@bad:   lda     #0
        sta     f_ok
@end:   kjsr     CLRCHN
        lda     #LFN
        kjsr     CLOSE
        lda     f_ok                    ; tout relu, et pas plus ?
        beq     @no
        lda     f_pos
        cmp     tlen
        bne     @no
        lda     f_pos+1
        cmp     tlen+1
        bne     @no
        clc
        rts
@no:    sec
        rts

        .bss
f_save: .res    NAMELEN
        .segment "HICODE"
m_absent: .byte "lecteur absent", 0
s_scr:    .byte "s0:", 0
s_ren:    .byte "r0:", 0
s_tmp:    .byte "ed-tmp", 0
s_tmpeq:  .byte "=ed-tmp", 0
