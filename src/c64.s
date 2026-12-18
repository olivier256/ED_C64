;
; c64.s - Les quelques routines d'ED qui ne peuvent pas etre en C
;
; Ce sont des routines que le processeur appelle lui-meme, ou que le
; KERNAL appelle au milieu de son propre code : elles doivent respecter
; ses conventions a l'octet pres. Tout le reste est en C.
;
;   copyhi    constructeur : au demarrage, recopie le code destine a la
;             RAM cachee sous le KERNAL (segment HICODE, voir ed.cfg)
;             a sa place, en $E000, et met a zero les variables qui le
;             suivent (HIBSS).
;   irq_ram   interruption quand le KERNAL est masque : on le remet le
;             temps de faire tourner l'horloge et de lire le clavier.
;   kbd_hook  choix de la table de decodage du clavier (voir kbd.c).
;   nmi_rti   RESTORE (NMI) ne fait plus rien, au lieu de ramener le BASIC.

        .export         _kbd_hook, _kbd_tabs, _nmi_rti, _irq_ram
        .constructor    copyhi
        .import         __HICODE_LOAD__, __HICODE_RUN__, __HICODE_SIZE__
        .import         __HIBSS_RUN__, __HIBSS_SIZE__
        .importzp       ptr1, ptr2

; ------------------------------------------------------------------------
; Recopie de HICODE en $E000. Une ecriture
; en $E000-$FFFF va toujours dans la RAM, meme quand le KERNAL est visible.

        .segment        "ONCE"

copyhi:
        lda     #<__HICODE_LOAD__
        sta     ptr1
        lda     #>__HICODE_LOAD__
        sta     ptr1+1
        lda     #<__HICODE_RUN__
        sta     ptr2
        lda     #>__HICODE_RUN__
        sta     ptr2+1
        ldx     #>(__HICODE_SIZE__ + 255)
        ldy     #0
@copy:  lda     (ptr1),y
        sta     (ptr2),y
        iny
        bne     @copy
        inc     ptr1+1
        inc     ptr2+1
        dex
        bne     @copy

        lda     #<__HIBSS_RUN__         ; HIBSS a zero, octet par octet
        sta     ptr1
        lda     #>__HIBSS_RUN__
        sta     ptr1+1
        lda     #<__HIBSS_SIZE__
        sta     ptr2
        lda     #>__HIBSS_SIZE__
        sta     ptr2+1
        ldy     #0
@zero:  lda     ptr2
        ora     ptr2+1
        beq     @done
        tya
        sta     (ptr1),y
        inc     ptr1
        bne     @next
        inc     ptr1+1
@next:  lda     ptr2
        bne     @dec
        dec     ptr2+1
@dec:   dec     ptr2
        jmp     @zero
@done:  rts

; ------------------------------------------------------------------------

        .bss

_kbd_tabs:
        .res    16                      ; 8 adresses de tables

        .code

; Interruption (60 fois par seconde) arrivee par le vecteur $FFFE en RAM,
; donc pendant que le KERNAL est masque. Elle fait ce que fait celle du
; KERNAL qui compte pour ED : horloge (UDTIM) et clavier (SCNKEY).
_irq_ram:
        pha
        txa
        pha
        tya
        pha
        lda     $01
        pha
        lda     #$36                    ; KERNAL et E/S visibles
        sta     $01
        jsr     $FFEA                   ; UDTIM
        jsr     $FF9F                   ; SCNKEY
        lda     $DC0D                   ; acquitte le CIA 1
        pla
        sta     $01
        pla
        tay
        pla
        tax
        pla
        rti

; Appelee par SCNKEY (vecteur KEYLOG, $028F) pour choisir la table qui
; traduit la touche en code. La table est prise dans kbd_tabs[], selon
; l'etat de Maj, C= et CTRL (octet $028D : bits 1, 2 et 4).
_kbd_hook:
        lda     $028D
        and     #7
        asl     a
        tax
        lda     _kbd_tabs,x
        sta     $F5
        lda     _kbd_tabs+1,x
        sta     $F6
        jmp     $EAE0                   ; suite du decodage dans le KERNAL

_nmi_rti:
        rti
