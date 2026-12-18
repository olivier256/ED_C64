;
; fdl.s - Boites "Ouvrir" et "Enregistrer sous", facon EDIT
;
; Ouvrir : nom du fichier (ou filtre, * au depart), lecteur en cours et
; nom de la disquette, liste des fichiers SEQ de la disquette et liste
; des lecteurs (8 a 11), qui remplace "Rep./Lecteur" : une disquette de
; 1541 n'a pas de repertoires.
; Enregistrer sous : la meme chose sans la liste des fichiers.
;
;   - Choisir un fichier dans la liste recopie son nom dans le champ.
;   - RETURN sur un lecteur : on lit sa disquette.
;   - Un nom avec * ou ? devient le filtre de la liste.
;   - Sinon, le nom est le fichier choisi : fdl_open et fdl_saveas le
;     rendent dans fd_out sous la forme "lecteur:nom".
;
; Le lecteur affiche (fd_dev) est garde d'une boite a l'autre. Un lecteur
; absent ou une disquette illisible donnent une boite d'erreur ; on reste
; alors ou l'on etait. Les noms des fichiers sont ranges dans le trou du
; tampon de texte, inutilise tant que la boite est ouverte.

        .include "ed.inc"
        .import kern

        .export fdl_open, fdl_saveas, fd_out
        .import dlg_run, dlg_box, dlg_fset, ctl_ptr, st_hint, render_all
        .import db_title, db_text, db_btns, db_n, db_def, db_esc, m_erreur
        .import fio_status, fio_msg, f_dev, present, fio_split, f_name
        .import scr_flush
        .importzp D_TITLE, D_H, D_W, D_SEP, D_CTL, D_NC, D_FOCUS, D_DEF
        .importzp D_CANCEL, D_HOOK
        .importzp F_TYPE, F_ROW, F_COL, F_W, F_H, F_TEXT, F_BUF, F_MAX
        .importzp F_VAL, F_TOP, F_N, F_ITEM, F_RO
        .importzp DC_TEXT, DC_EDIT, DC_CHECK, DC_LIST, DC_BTN, DE_ENTER, DE_MOVE

FDMAX   = 64                            ; fichiers dans la liste
FNLEN   = 16                            ; nom CBM : 16 caracteres
LFN_DIR = 3

I_NAME  = 1                             ; elements des boites
I_PATH  = 2
I_FILES = 4
I_DRV   = 6
NCTL    = 9

CHKIN   = $FFC6
CHRIN   = $FFCF
CLRCHN  = $FFCC
CLOSE   = $FFC3
OPEN    = $FFC0
SETLFS  = $FFBA
SETNAM  = $FFBD
ST      = $90
        .segment "HICODE"
fd_dev: .byte   8                       ; lecteur affiche
fd_pat: .byte   "*", 0                  ; filtre de la liste
        .res    FNLEN - 1

        .rodata
s_dollar: .byte "$"                     ; lu par le KERNAL : hors de HICODE
        .bss
fd_disk: .res   FNLEN + 1               ; nom de la disquette
files:   .res   FDMAX * 2               ; adresses des noms
nfiles:  .res   1
nmax:    .res   1
field:   .res   FNLEN + 1               ; champ "Nom"
path:    .res   SCOLS                   ; "Lecteur 8 : DISQUE"
fd_out:  .res   NAMELEN                 ; nom complet choisi
ctl:     .res   NCTL * 16
dlg:     .res   13
is_open: .res   1
line:    .res   40                      ; une ligne du repertoire
store:   .res   2                       ; ou ranger le prochain nom
fd_new:  .res   1
errtxt:  .res   64
tmpdev:  .res   1
        .segment "HICODE"
; ------------------------------------------------------------ outils
; Entier A (< 100) en decimal a l'adresse ptr2,y ; Y avance
itos:   cmp     #10
        bcc     @one
        ldx     #0
:       cmp     #10
        bcc     :+
        sbc     #10
        inx
        bne     :-
:       pha
        txa
        clc
        adc     #'0'
        sta     (ptr2),y
        iny
        pla
@one:   clc
        adc     #'0'
        sta     (ptr2),y
        iny
        rts

; Le motif fd_pat correspond-il a la chaine ptr1 ? (* : tout le reste,
; ? : un caractere) ; C = 1 si oui
match:  ldy     #0
@lp:    lda     fd_pat,y
        beq     @end
        cmp     #'*'
        beq     @yes
        cmp     #'?'
        beq     @any
        cmp     (ptr1),y
        bne     @no
        iny
        bne     @lp
@any:   lda     (ptr1),y
        beq     @no
        iny
        bne     @lp
@end:   lda     (ptr1),y
        beq     @yes
@no:    clc
        rts
@yes:   sec
        rts

; Le champ contient-il * ou ? ; C = 1 si oui
wild:   ldy     #0
:       lda     field,y
        beq     :+
        cmp     #'*'
        beq     @yes
        cmp     #'?'
        beq     @yes
        iny
        bne     :-
:       clc
        rts
@yes:   sec
        rts

; path = "Lecteur N : DISQUE"
make_path:
        ldx     #0
:       lda     s_drive,x
        beq     :+
        sta     path,x
        inx
        bne     :-
:       txa
        tay
        lda     #<path
        sta     ptr2
        lda     #>path
        sta     ptr2+1
        lda     fd_dev
        jsr     itos
        ldx     #0
:       lda     s_sep,x
        beq     :+
        sta     path,y
        iny
        inx
        bne     :-
:       ldx     #0
:       lda     fd_disk,x
        sta     path,y
        beq     :+
        iny
        inx
        bne     :-
:       rts

; ------------------------------------------------------------ repertoire
; Lit le repertoire de la disquette du lecteur A ; C = 1 si echec
read_dir:
        sta     tmpdev
        sta     f_dev
        lda     #<h_read
        ldx     #>h_read
        jsr     st_hint
        jsr     scr_flush
        jsr     present
        bcc     :+
        rts
:       ; les noms iront dans le trou du tampon de texte
        lda     g0
        sta     store
        lda     g0+1
        sta     store+1
        jsr     gap_room                ; nmax = min(FDMAX, place / 17)
        lda     #0
        sta     nfiles
        sta     fd_disk
        lda     #1                      ; OPEN 3, dev, 0, "$"
        ldx     #<s_dollar
        ldy     #>s_dollar
        kjsr     SETNAM
        lda     #LFN_DIR
        ldx     tmpdev
        ldy     #0
        kjsr     SETLFS
        kjsr     OPEN
        bcs     @fail
        ldx     #LFN_DIR
        kjsr     CHKIN
        bcs     @fail
        kjsr     CHRIN                   ; adresse de chargement
        kjsr     CHRIN
        lda     #1
        sta     fd_new                  ; la premiere ligne : l'en-tete
@line:  kjsr     CHRIN                   ; lien vers la ligne suivante
        sta     tmp1
        kjsr     CHRIN
        ora     tmp1
        beq     @end
        lda     ST
        bne     @end
        kjsr     CHRIN                   ; numero de ligne : les blocs
        kjsr     CHRIN
        ldy     #0                      ; le texte, jusqu'au 0
:       kjsr     CHRIN
        sta     line,y
        beq     :+
        lda     ST
        bne     @end
        cpy     #39
        bcs     :-
        iny
        bne     :-
:       jsr     parse
        jmp     @line
@end:   kjsr     CLRCHN
        lda     #LFN_DIR
        kjsr     CLOSE
        jsr     fio_status
        cmp     #20
        bcs     @bad
        lda     tmpdev
        sta     fd_dev
        clc
        rts
@fail:  kjsr     CLRCHN
        lda     #LFN_DIR
        kjsr     CLOSE
@bad:   sec
        rts

; nmax = min(FDMAX, place libre / 17)
gap_room:
        sec
        lda     g1
        sbc     g0
        sta     w1
        lda     g1+1
        sbc     g0+1
        sta     w1+1
        ldx     #0
:       cpx     #FDMAX
        bcs     :+
        lda     w1
        sec
        sbc     #FNLEN + 1
        tay
        lda     w1+1
        sbc     #0
        bcc     :+
        sta     w1+1
        sty     w1
        inx
        bne     :-
:       stx     nmax
        rts

; Une ligne du repertoire : "nom" et type ; l'en-tete donne le nom de la
; disquette
parse:  ldy     #0                      ; premier guillemet
:       lda     line,y
        bne     @fx2
        jmp     @no
@fx2:
        iny
        cmp     #'"'
        bne     :-
        ldx     #0                      ; le nom, jusqu'au guillemet suivant
:       lda     line,y
        bne     @fx1
        jmp     @no
@fx1:
        cmp     #'"'
        beq     :+
        sta     tmp_name,x
        iny
        inx
        cpx     #FNLEN
        bcc     :-
:       lda     #0
        sta     tmp_name,x
        iny
        lda     fd_new
        beq     @file
        lda     #0                      ; en-tete : nom de la disquette
        sta     fd_new
        ldx     #0
:       lda     tmp_name,x
        sta     fd_disk,x
        beq     @no
        inx
        bne     :-
@file:  ; type : apres les espaces, "seq"
:       lda     line,y
        cmp     #' '
        bne     :+
        iny
        bne     :-
:       ldx     #0
:       lda     line,y
        cmp     s_seq,x
        bne     @no
        iny
        inx
        cpx     #3
        bcc     :-
        lda     #<tmp_name              ; filtre
        sta     ptr1
        lda     #>tmp_name
        sta     ptr1+1
        jsr     match
        bcc     @no
        lda     nfiles
        cmp     nmax
        bcs     @no
        asl     a                       ; files[n] = store
        tax
        lda     store
        sta     files,x
        sta     ptr2
        lda     store+1
        sta     files+1,x
        sta     ptr2+1
        ldy     #0
:       lda     tmp_name,y
        sta     (ptr2),y
        beq     :+
        iny
        bne     :-
:       clc
        lda     store
        adc     #FNLEN + 1
        sta     store
        bcc     :+
        inc     store+1
:       inc     nfiles
@no:    rts

        .bss
tmp_name: .res  FNLEN + 1
        .segment "HICODE"
; Listes a jour apres une lecture du repertoire
refresh:
        jsr     make_path
        ldx     #I_FILES
        jsr     ctl_ptr
        lda     nfiles
        ldy     #F_N
        sta     (c_ptr),y
        lda     #0
        ldy     #F_VAL
        sta     (c_ptr),y
        ldy     #F_TOP
        sta     (c_ptr),y
        ldx     #I_DRV
        jsr     ctl_ptr
        lda     fd_dev
        sec
        sbc     #8
        ldy     #F_VAL
        sta     (c_ptr),y
        rts

; Boite d'erreur : lecteur A absent ou disquette illisible
err_drive:
        pha
        lda     #<errtxt
        sta     ptr2
        lda     #>errtxt
        sta     ptr2+1
        ldy     #0
:       lda     s_errd1,y
        beq     :+
        sta     (ptr2),y
        iny
        bne     :-
:       pla
        jsr     itos
        ldx     #0
:       lda     s_errd2,x
        sta     (ptr2),y
        beq     :+
        iny
        inx
        bne     :-
:       lda     fio_msg                 ; message du lecteur, s'il en a un
        sec
        sbc     #'0'
        cmp     #10
        bcs     @box
        lda     #13
        sta     (ptr2),y
        iny
        sta     (ptr2),y
        iny
        ldx     #0
:       lda     fio_msg,x
        sta     (ptr2),y
        beq     @box
        iny
        inx
        cpx     #30
        bcc     :-
        lda     #0
        sta     (ptr2),y
@box:   lda     #<m_erreur
        sta     db_title
        lda     #>m_erreur
        sta     db_title+1
        lda     #<errtxt
        sta     db_text
        lda     #>errtxt
        sta     db_text+1
        lda     #<ok_btn
        sta     db_btns
        lda     #>ok_btn
        sta     db_btns+1
        lda     #1
        sta     db_n
        lda     #0
        sta     db_def
        sta     db_esc
        jsr     dlg_box
        jmp     render_all

; ------------------------------------------------------------ hook
; A = evenement, X = element ; C = 1 pour fermer la boite
hook:   cmp     #DE_MOVE
        bne     @enter
        cpx     #I_FILES                ; un fichier choisi : son nom
        bne     @stay
        lda     nfiles
        beq     @stay
@copyf: ldx     #I_FILES
        jsr     ctl_ptr
        ldy     #F_VAL
        lda     (c_ptr),y
        asl     a
        tax
        lda     files,x
        sta     ptr1
        lda     files+1,x
        sta     ptr1+1
        ldx     #I_NAME
        jsr     ctl_ptr
        jsr     dlg_fset
@stay:  clc
        rts
@enter: ldy     #D_FOCUS
        lda     (d_ptr),y
        cmp     #I_DRV                  ; RETURN sur un lecteur
        bne     @notdrv
        ldx     #I_DRV
        jsr     ctl_ptr
        ldy     #F_VAL
        lda     (c_ptr),y
        clc
        adc     #8
        pha
        jsr     read_dir
        pla
        bcc     :+
        jsr     err_drive
        lda     fd_dev
        jsr     read_dir
:       jsr     refresh
        clc
        rts
@notdrv:cmp     #I_FILES                ; RETURN sur un fichier
        bne     :+
        lda     nfiles
        beq     :+
        jsr     @copyf
:       lda     field
        beq     @stay
        jsr     wild
        bcc     @name
        ldx     #0                      ; nouveau filtre
:       lda     field,x
        sta     fd_pat,x
        beq     :+
        inx
        bne     :-
:       lda     fd_dev
        jsr     read_dir
        bcc     :+
        lda     fd_dev
        jsr     err_drive
:       jsr     refresh
        clc
        rts
@name:  lda     #<fd_out                ; fd_out = "dev:nom"
        sta     ptr2
        lda     #>fd_out
        sta     ptr2+1
        ldy     #0
        lda     fd_dev
        jsr     itos
        lda     #':'
        sta     fd_out,y
        iny
        ldx     #0
:       lda     field,x
        sta     fd_out,y
        beq     :+
        iny
        inx
        bne     :-
:       sec
        rts

; ------------------------------------------------------------ la boite
; Element X : type A, rangee, colonne, largeur, hauteur et texte pris
; dans les 6 octets qui suivent l'appel
cset:   sta     tmp1
        pla
        sta     ptr4
        pla
        sta     ptr4+1
        jsr     ctl_ptr
        ldy     #15                     ; a zero
        lda     #0
:       sta     (c_ptr),y
        dey
        bpl     :-
        lda     tmp1
        ldy     #F_TYPE
        sta     (c_ptr),y
        ldy     #1
        lda     (ptr4),y
        ldy     #F_ROW
        sta     (c_ptr),y
        ldy     #2
        lda     (ptr4),y
        ldy     #F_COL
        sta     (c_ptr),y
        ldy     #3
        lda     (ptr4),y
        ldy     #F_W
        sta     (c_ptr),y
        ldy     #4
        lda     (ptr4),y
        ldy     #F_H
        sta     (c_ptr),y
        ldy     #5
        lda     (ptr4),y
        ldy     #F_TEXT
        sta     (c_ptr),y
        ldy     #6
        lda     (ptr4),y
        ldy     #F_TEXT+1
        sta     (c_ptr),y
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

; La boite elle-meme, titre A/X, champ initialise depuis ptr1
run_box:
        sta     dlg+D_TITLE
        stx     dlg+D_TITLE+1
        ldy     #0                      ; champ = ptr1
:       lda     (ptr1),y
        sta     field,y
        beq     :+
        iny
        cpy     #FNLEN
        bcc     :-
        lda     #0
        sta     field,y
:       lda     #<ctl
        sta     dlg+D_CTL
        lda     #>ctl
        sta     dlg+D_CTL+1
        lda     #<dlg
        sta     d_ptr
        lda     #>dlg
        sta     d_ptr+1
        lda     fd_dev
        jsr     read_dir
        bcc     :+
        lda     fd_dev
        jsr     err_drive
        lda     #0
        sta     fd_disk
        sta     nfiles
:       ldx     #0
        lda     #DC_TEXT
        jsr     cset
        .byte   2, 2, 0, 0
        .word   s_nom
        ldx     #I_NAME
        lda     #DC_EDIT
        jsr     cset
        .byte   2, 9, 26, 0
        .word   0
        jsr     ctl_ptr
        lda     #<field
        ldy     #F_BUF
        sta     (c_ptr),y
        lda     #>field
        iny
        sta     (c_ptr),y
        lda     #FNLEN
        ldy     #F_MAX
        sta     (c_ptr),y
        ldx     #I_PATH
        lda     #DC_TEXT
        jsr     cset
        .byte   4, 2, 34, 0
        .word   path
        lda     is_open
        beq     @saveas
        ldx     #3
        lda     #DC_TEXT
        jsr     cset
        .byte   6, 3, 0, 0
        .word   s_files
        ldx     #I_FILES
        lda     #DC_LIST
        jsr     cset
        .byte   7, 2, 22, 10
        .word   0
        jsr     ctl_ptr
        lda     #<files
        ldy     #F_ITEM
        sta     (c_ptr),y
        lda     #>files
        iny
        sta     (c_ptr),y
        ldx     #5
        lda     #DC_TEXT
        jsr     cset
        .byte   6, 26, 0, 0
        .word   s_drv
        ldx     #I_DRV
        lda     #DC_LIST
        jsr     cset
        .byte   7, 26, 10, 10
        .word   0
        lda     #17
        bne     @sep
@saveas:ldx     #3
        lda     #DC_TEXT
        jsr     cset
        .byte   6, 3, 0, 0
        .word   s_empty
        ldx     #I_FILES
        lda     #DC_TEXT
        jsr     cset
        .byte   6, 3, 0, 0
        .word   s_empty
        ldx     #5
        lda     #DC_TEXT
        jsr     cset
        .byte   6, 3, 0, 0
        .word   s_drv
        ldx     #I_DRV
        lda     #DC_LIST
        jsr     cset
        .byte   7, 2, 10, 6
        .word   0
        lda     #13
@sep:   sta     dlg+D_SEP
        clc
        adc     #3
        sta     dlg+D_H
        ldx     #I_DRV
        jsr     ctl_ptr
        lda     #<drives
        ldy     #F_ITEM
        sta     (c_ptr),y
        lda     #>drives
        iny
        sta     (c_ptr),y
        lda     #4
        ldy     #F_N
        sta     (c_ptr),y
        ldx     #7
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   s_ok
        ldx     #8
        lda     #DC_BTN
        jsr     cset
        .byte   0, 0, 0, 0
        .word   s_cancel
        lda     #38
        sta     dlg+D_W
        lda     #NCTL
        sta     dlg+D_NC
        lda     #7
        sta     dlg+D_DEF
        lda     #8
        sta     dlg+D_CANCEL
        lda     #I_NAME
        sta     dlg+D_FOCUS
        lda     #<hook
        sta     dlg+D_HOOK
        lda     #>hook
        sta     dlg+D_HOOK+1
        jsr     refresh
        lda     #<dlg
        ldx     #>dlg
        jsr     dlg_run
        cmp     #8                      ; C = 1 si Annuler
        bne     :+
        sec
        rts
:       clc
        rts

; Ouvrir : C = 0 et fd_out = nom choisi ; C = 1 : Annuler
fdl_open:
        lda     #1
        sta     is_open
        lda     #<fd_pat
        sta     ptr1
        lda     #>fd_pat
        sta     ptr1+1
        lda     #<t_open
        ldx     #>t_open
        jmp     run_box

; Enregistrer sous : ptr1 = nom en cours ("8:nom" ou vide)
fdl_saveas:
        lda     #0
        sta     is_open
        ldy     #0
        lda     (ptr1),y
        beq     :+
        jsr     fio_split               ; le lecteur et le nom en cours
        lda     f_dev
        sta     fd_dev
        lda     #<f_name
        sta     ptr1
        lda     #>f_name
        sta     ptr1+1
:       lda     #<t_saveas
        ldx     #>t_saveas
        jmp     run_box
        .segment "HICODE"
t_open:   .byte "Ouvrir", 0
t_saveas: .byte "Enregistrer sous", 0
s_nom:    .byte "Nom :", 0
s_files:  .byte "Fichiers", 0
s_drv:    .byte "Lecteur", 0
s_empty:  .byte 0
s_ok:     .byte "OK", 0
s_cancel: .byte "Annuler", 0
s_drive:  .byte "Lecteur ", 0
s_sep:    .byte " : ", 0
s_seq:    .byte "seq"
h_read:   .byte "Lecture de la disquette...", 0
s_errd1:  .byte "Lecteur ", 0
s_errd2:  .byte " absent,", 13, "ou disquette illisible.", 0
d8:       .byte "8", 0
d9:       .byte "9", 0
d10:      .byte "10", 0
d11:      .byte "11", 0
drives:   .word d8, d9, d10, d11
ok_btn:   .word s_ok
