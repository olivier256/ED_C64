/*
 * scr.c - Ecran : dessin direct dans la memoire video
 *
 * Les caracteres vont dans la memoire d'ecran ($0400), leurs couleurs
 * dans la memoire des couleurs ($D800). Pas d'image de travail comme
 * dans la version DOS : elle couterait 2 Ko. On redessine une case avec
 * sa nouvelle valeur, sans l'effacer d'abord : une case qui ne change
 * pas ne bouge pas a l'ecran.
 *
 * Les fonctions de dessin recoivent du PETSCII, comme le texte ; la
 * table p2s le convertit en codes d'ecran.
 *
 * Le C64 n'a pas de curseur materiel en dehors de l'editeur d'ecran du
 * KERNAL : le curseur est une case inversee, qui clignote pendant
 * l'attente du clavier. Sa couleur dit le mode de frappe.
 */

#include <string.h>
#include "ed.h"

#define VIC     ((unsigned char *)0xD000)

unsigned char p2s[256];
unsigned rowoff[SROWS];                 /* debut de chaque rangee : row * 40 */
unsigned char scr_over = 1;             /* une boite a ete dessinee (scr_box) */

static unsigned cur_i = 0xFFFF;         /* case du curseur, ou 0xFFFF */
static unsigned char cur_col = CUR_INS;
static unsigned char cur_on = 0;        /* case inversee a l'ecran */
static unsigned char cur_save;          /* sa couleur d'origine */
static unsigned char blink_t = 0;
static unsigned char old20, old21, old18;

/* Conversion PETSCII -> code d'ecran ; les codes de commande (qu'un
   fichier peut contenir) s'affichent en point d'interrogation inverse */
static void make_p2s(void)
{
    int c;
    unsigned char s;

    for (c = 0; c < 256; c++) {
        if (c < 0x20 || (c >= 0x80 && c < 0xA0)) s = 0x3F | 0x80;
        else if (c < 0x40) s = c;
        else if (c < 0x60) s = c - 0x40;
        else if (c < 0x80) s = c - 0x20;
        else if (c < 0xC0) s = c - 0x40;
        else if (c < 0xFF) s = c - 0x80;
        else s = 0x5E;
        p2s[c] = s;
    }
}

int scr_init(void)
{
    unsigned char r;

    make_p2s();
    for (r = 0; r < SROWS; r++)
        rowoff[r] = r * SCOLS;
    old20 = VIC[0x20];
    old21 = VIC[0x21];
    old18 = VIC[0x18];
    VIC[0x20] = C_BLACK;                /* bordure */
    VIC[0x21] = C_BLUE;                 /* fond */
    VIC[0x18] = 0x17;                   /* jeu minuscules/majuscules */
    *(unsigned char *)0x0291 = 0x80;    /* Maj+C= ne change plus de jeu */
    memset(VRAM, ' ', SCOLS * SROWS);
    memset(CRAM, A_TEXT, SCOLS * SROWS);
    return 1;
}

void scr_done(void)
{
    VIC[0x20] = old20;
    VIC[0x21] = old21;
    VIC[0x18] = old18;
    *(unsigned char *)0x0291 = 0;
    memset(VRAM, ' ', SCOLS * SROWS);
    memset(CRAM, C_LGREY, SCOLS * SROWS);
}

/* Montre ou cache le curseur (case inversee) */
static void cur_show(unsigned char on)
{
    if (cur_i == 0xFFFF || on == cur_on) return;
    VRAM[cur_i] ^= 0x80;
    if (on) {
        cur_save = CRAM[cur_i];
        CRAM[cur_i] = cur_col;
    } else
        CRAM[cur_i] = cur_save;
    cur_on = on;
}

/* Avant de dessiner : le curseur ne doit pas etre a l'ecran, sinon on
   dessinerait par-dessus une case inversee */
void scr_begin(void)
{
    cur_show(0);
}

/* Apres avoir dessine : le curseur revient, allume */
void scr_flush(void)
{
    cur_show(1);
    blink_t = *(unsigned char *)0xA2;
}

void scr_cursor(unsigned char row, unsigned char col)
{
    cur_show(0);
    cur_i = row < SROWS ? rowoff[row] + col : 0xFFFF;
    cur_show(1);
    blink_t = *(unsigned char *)0xA2;
}

void scr_shape(int insert)
{
    cur_show(0);
    cur_col = insert ? CUR_INS : CUR_OVR;
    cur_show(1);
}

/* Appelee pendant l'attente du clavier : clignotement (1/3 s) */
void scr_blink(void)
{
    unsigned char t = *(unsigned char *)0xA2;

    if ((unsigned char)(t - blink_t) >= 20) {
        blink_t = t;
        cur_show(!cur_on);
    }
}

void scr_puts(unsigned char row, unsigned char col, char *s, unsigned char attr)
{
    register unsigned char *v, *c;
    unsigned char rv = attr & R, co = attr & 15;

    v = VRAM + rowoff[row];
    c = CRAM + rowoff[row];
    for (; *s && col < SCOLS; s++, col++) {
        v[col] = p2s[(unsigned char)*s] ^ rv;
        c[col] = co;
    }
}

void scr_fill(unsigned char row, unsigned char col, unsigned char n,
              unsigned char ch, unsigned char attr)
{
    unsigned i = rowoff[row] + col;

    if (col + n > SCOLS) n = SCOLS - col;
    memset(VRAM + i, p2s[ch] ^ (attr & R), n);
    memset(CRAM + i, attr & 15, n);
}

/* Change l'attribut sans toucher aux caracteres */
void scr_attr(unsigned char row, unsigned char col, unsigned char n, unsigned char attr)
{
    unsigned i = rowoff[row] + col;
    unsigned char rv = attr & R, co = attr & 15;

    for (; n > 0 && col < SCOLS; n--, col++, i++) {
        VRAM[i] = (VRAM[i] & 0x7F) | rv;
        CRAM[i] = co;
    }
}

/* Ombre d'une boite : une colonne a droite, une rangee en dessous,
   decalees d'une case. Les caracteres dessous restent visibles. */
void scr_shadow(unsigned char r0, unsigned char c0, unsigned char h, unsigned char w)
{
    unsigned char r;

    for (r = r0 + 1; r <= r0 + h && r < SROW; r++)
        scr_attr(r, c0 + w, 1, A_DSHAD);
    if (r0 + h < SROW)
        scr_attr(r0 + h, c0 + 1, w, A_DSHAD);
}

/* Cadre de h rangees sur w colonnes, interieur vide */
void scr_box(unsigned char r0, unsigned char c0, unsigned char h,
             unsigned char w, unsigned char attr)
{
    unsigned char r;

    scr_over = 1;
    scr_fill(r0, c0, 1, G_TL, attr);
    scr_fill(r0, c0 + 1, w - 2, G_H, attr);
    scr_fill(r0, c0 + w - 1, 1, G_TR, attr);
    for (r = r0 + 1; r < r0 + h - 1; r++) {
        scr_fill(r, c0, 1, G_V, attr);
        scr_fill(r, c0 + 1, w - 2, ' ', attr);
        scr_fill(r, c0 + w - 1, 1, G_V, attr);
    }
    scr_fill(r0 + h - 1, c0, 1, G_BL, attr);
    scr_fill(r0 + h - 1, c0 + 1, w - 2, G_H, attr);
    scr_fill(r0 + h - 1, c0 + w - 1, 1, G_BR, attr);
}

/* Libelle avec lettre d'acces : '&' precede la lettre, dessinee avec
   l'attribut hot (0 : pas de mise en valeur) */
void scr_hot(unsigned char row, unsigned char col, char *s,
             unsigned char attr, unsigned char hot)
{
    register unsigned char *v, *c;
    unsigned char a;

    v = VRAM + rowoff[row];
    c = CRAM + rowoff[row];
    for (; *s && col < SCOLS; s++, col++) {
        a = attr;
        if (*s == '&' && s[1]) {
            s++;
            if (hot) a = hot;
        }
        v[col] = p2s[(unsigned char)*s] ^ (a & R);
        c[col] = a & 15;
    }
}
