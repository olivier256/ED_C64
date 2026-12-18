/*
 * ed.h - Declarations communes de l'editeur ED pour Commodore 64
 *
 * Portage de la version DOS 5.0.2 (Turbo C 2.0) vers cc65.
 * Ecran texte 40x25, texte en PETSCII, fichiers SEQ sur disquette.
 *
 * Memoire :
 *   - le texte est un tampon a trou ("gap buffer") en memoire
 *     principale, sous $D000 ;
 *   - les reserves (presse-papiers, annulation) vivent dans les 4 Ko
 *     de RAM caches sous les entrees-sorties ($D000-$DFFF), comme les
 *     pages EMS de la version DOS ;
 *   - une partie du code tourne dans les 8 Ko caches sous le KERNAL
 *     ($E000-$FFF9), voir ed.cfg et c64.s.
 * Pas d'extension memoire.
 *
 * Une position est un entier 16 bits : le texte tient de toute facon
 * dans moins de 64 Ko.
 */

#ifndef ED_H
#define ED_H

/* Numero de version : defini ici, et nulle part ailleurs */
#define ED_VERSION "5.0.2-c64"

typedef unsigned int pos_t;         /* position dans le texte */

#define NOPOS   0xFFFFu             /* "aucune position" */

#define SCOLS   40                  /* ecran 40x25 */
#define SROWS   25

/*
 * Couleurs. Le C64 n'a qu'une couleur de fond pour tout l'ecran (bleu).
 * Un caractere en negatif (bit R) prend sa couleur comme fond et le
 * bleu comme couleur du trace : c'est ce qui permet les barres et les
 * boites grises. Un attribut = R eventuel + une couleur du C64.
 */
#define R       0x80                /* caractere en negatif */

#define C_BLACK  0
#define C_WHITE  1
#define C_RED    2
#define C_CYAN   3
#define C_BLUE   6
#define C_YELLOW 7
#define C_LRED   10
#define C_DGREY  11
#define C_GREY   12
#define C_LGREY  15

#define A_TEXT  C_LGREY             /* gris sur bleu */
#define A_SEL   (R | C_LGREY)       /* bleu sur gris : selection */
#define A_FRAME C_LGREY             /* cadre */
#define A_TITLE (R | C_LGREY)       /* nom du fichier, en negatif */
#define A_STAT  (R | C_CYAN)        /* barre d'etat */
#define A_STAT2 (R | C_CYAN)        /* partie droite */
#define A_WARN  (R | C_LRED)        /* avertissement */
#define A_SBAR  C_GREY              /* rail de la barre de defilement */
#define A_THUMB (R | C_BLACK)       /* curseur de la barre : pave noir */

/* Menus (mnu.c) */
#define A_MENU  (R | C_LGREY)       /* barre et menus : bleu sur gris */
#define A_MHOT  (R | C_WHITE)       /* lettre d'acces : case blanche */
#define A_MSEL  C_WHITE             /* element choisi : blanc sur bleu */
#define A_MSELH C_YELLOW            /* ...sa lettre d'acces */
#define A_MDIS  (R | C_GREY)        /* element indisponible */
#define A_MSDIS C_GREY              /* ...et choisi */

/* Boites de dialogue (dlg.c) */
#define A_DLG   (R | C_LGREY)       /* fond de la boite */
#define A_DERR  (R | C_LRED)        /* titre "Erreur" */
#define A_DSHAD (R | C_BLACK)       /* ombre */
#define A_DFSEL C_LGREY             /* texte selectionne d'un champ */
#define A_DLSEL C_WHITE             /* element choisi d'une liste active */
#define A_DBDEF (R | C_WHITE)       /* crochets du bouton actif */

/* Couleurs du curseur : insertion, remplacement */
#define CUR_INS C_WHITE
#define CUR_OVR C_YELLOW

/* Traits (codes PETSCII du jeu minuscules) */
#define G_H     0xC0                /* horizontal */
#define G_V     0xDD                /* vertical */
#define G_TL    0xB0                /* coin haut gauche */
#define G_TR    0xAE                /* coin haut droit */
#define G_BL    0xAD                /* coin bas gauche */
#define G_BR    0xBD                /* coin bas droit */
#define G_LT    0xAB                /* depart a gauche d'un trait */
#define G_RT    0xB3                /* arrivee a droite d'un trait */
#define G_SH    0xA6                /* trame */

/* Disposition de l'ecran, facon EDIT :
 *   rangee 0       barre de menus
 *   rangee 1       haut du cadre, nom du fichier en negatif
 *   rangees 2-22   texte (21 rangees)
 *   rangee 23      bas du cadre
 *   rangee 24      barre d'etat
 */
#define MROW    0                   /* barre de menus */
#define TROW0   2                   /* premiere rangee de texte */
#define TROWS   21                  /* rangees 2 a 22 */
#define TCOL0   1                   /* premiere colonne de texte */
#define TCOLS   38                  /* colonnes 1 a 38 */
#define SROW    (SROWS - 1)         /* barre d'etat */
/* Largeur de coupure des rangees : une colonne de moins que la zone de
 * texte, pour que le curseur puisse se placer apres le dernier caractere
 * d'une rangee pleine. Seul endroit ou cette largeur est definie. */
#define LAYW    (TCOLS - 1)

/* Fin de paragraphe : RETURN en PETSCII ('\n' vaut 13 avec cc65) */
#define NL      '\n'

/* ------------------------------------------------------------ buf.c */
/*
 * Le texte est un tampon a trou. Les positions vont de 0 a BLEN().
 * Un pointeur rendu par buf_span() n'est valable que jusqu'au
 * prochain appel d'une fonction buf_*.
 */
extern pos_t b_total;               /* longueur du texte */
extern pos_t b_cap;                 /* capacite du tampon */

#define BLEN()    (b_total)

int   buf_init(void);
void  buf_done(void);
void  buf_reset(void);
int   buf_at(pos_t p);
unsigned char *buf_span(pos_t p, unsigned *n);
unsigned char *buf_gap(unsigned *n);    /* trou place en fin de texte */
void  buf_grow(unsigned n);             /* n octets ecrits dans le trou */
unsigned char *buf_scratch(unsigned *n);    /* le trou, comme brouillon */
int   buf_insch(pos_t p, int c);
int   buf_ins(pos_t p, char *s, unsigned n);
void  buf_del(pos_t p, pos_t n);
int   buf_setclip(pos_t a, pos_t b);
pos_t buf_cliplen(void);

/* Reserves : copies de texte hors du document (RAM sous les E/S) */
#define ST_CLIP   0                 /* presse-papiers */
#define ST_JRN    1                 /* journal d'annulation (pile) */
#define ST_RED    2                 /* journal de refaire (pile) */
#define ST_UDEL   3                 /* annulation : texte supprime */
#define ST_UINS   4                 /* annulation : texte insere */
#define NST       5

void  st_clear(int s);
pos_t st_len(int s);
int   st_set(int s, pos_t a, pos_t b);
int   st_copy(int d, int src, pos_t n);
int   st_putc(int s, int c);
void  st_unputc(int s);
int   st_pushc(int s, int c);
pos_t st_insert(int s, pos_t p);

/* Journaux : piles de modifications (position, texte supprime UDEL,
   texte insere UINS), memorisees dans une reserve */
pos_t jn_len(int j);
int   jn_push(int j, pos_t p);          /* UDEL/UINS -> sommet ; 0 si memoire pleine */
int   jn_pop(int j, pos_t *p);          /* sommet -> UDEL/UINS ; 0 si vide ou memoire pleine */
int   jn_drop_oldest(int j);            /* oublie la plus ancienne ; 0 si vide */
pos_t buf_find(pos_t p, int ch);
pos_t buf_rfind(pos_t p, int ch);
pos_t buf_search(pos_t from, char *pat, int n, int exact);   /* exact : casse */
void  buf_mem(unsigned *tused, unsigned *rused, unsigned *rcap);

/* ------------------------------------------------------------ lay.c */
extern int   lay_w;
extern pos_t lay_cur, lay_sa, lay_sb;
extern int   lay_curcol;

pos_t lay_row(pos_t s, int srow);       /* srow < 0 : rien a dessiner */
pos_t row_start(pos_t p);
int   col_of(pos_t r, pos_t p);
pos_t pos_at_col(pos_t r, int goal);

/* ------------------------------------------------------------ scr.c */
#define VRAM    ((unsigned char *)0x0400)   /* memoire d'ecran */
#define CRAM    ((unsigned char *)0xD800)   /* memoire des couleurs */

extern unsigned char p2s[256];              /* PETSCII -> code d'ecran */
extern unsigned rowoff[SROWS];              /* debut de chaque rangee */
extern unsigned char scr_over;              /* une boite ou un menu a ete dessine */

int  scr_init(void);
void scr_done(void);
void scr_begin(void);
void scr_flush(void);
void scr_cursor(unsigned char row, unsigned char col);
void scr_shape(int insert);
void scr_blink(void);
void scr_puts(unsigned char row, unsigned char col, char *s, unsigned char attr);
void scr_fill(unsigned char row, unsigned char col, unsigned char n,
              unsigned char ch, unsigned char attr);
void scr_attr(unsigned char row, unsigned char col, unsigned char n, unsigned char attr);
void scr_shadow(unsigned char r0, unsigned char c0, unsigned char h, unsigned char w);
void scr_box(unsigned char r0, unsigned char c0, unsigned char h,
             unsigned char w, unsigned char attr);
void scr_hot(unsigned char row, unsigned char col, char *s,
             unsigned char attr, unsigned char hot);

/* ------------------------------------------------------------ kbd.c */
/*
 * ED tourne avec le KERNAL masque ($01 = $35) : 8 Ko de RAM de plus
 * en $E000 pour le code (voir ed.cfg et c64.s). On ne le remet que le
 * temps d'un appel aux routines d'entree-sortie (fio.c, fdl.c) ; les
 * interruptions le remettent d'elles-memes (irq_ram, c64.s). Pendant
 * qu'il est visible, on n'appelle rien qui soit en $E000.
 */
#define KERNAL_ON()   (*(unsigned char *)1 = 0x36)
#define KERNAL_OFF()  (*(unsigned char *)1 = 0x35)

void kbd_init(void);
void kbd_done(void);
int  kbd_pending(void);
int  kbd_get(int *shift);
int  key_cmd(int code);
int  kbd_alttap(void);
int  kbd_altdown(void);
int  kbd_wait(void);
unsigned kbd_ticks(void);           /* horloge, en 1/60 s */
int  printable(int k);

/* ------------------------------------------------------------ dlg.c */
extern int dlg_avoid;               /* rangee a ne pas couvrir, ou -1 */
extern void (*ui_paint)(void);      /* redessine tout l'ecran dans scr_* */

int  dlg_box(char *title, char *text, char *btn[], int nbtn, int def, int esc);
void st_hint(char *s);              /* aide dans la barre d'etat */

/* Elements d'une boite de dialogue complexe (dlg_run) */
#define DC_TEXT  0                  /* texte fixe */
#define DC_EDIT  1                  /* champ de saisie */
#define DC_CHECK 2                  /* case a cocher */
#define DC_LIST  3                  /* liste (cadre compris) */
#define DC_BTN   4                  /* bouton */

struct dctl {
    unsigned char type;
    unsigned char row, col, w, h;   /* dans la boite ; h : listes */
    char *text;                     /* libelle ; DC_TEXT : texte affiche */
    char *buf;                      /* DC_EDIT : texte saisi */
    unsigned char max;              /* DC_EDIT : longueur maximale */
    int  val;                       /* case : 0/1 ; liste : element choisi */
    int  top;                       /* liste : premier element visible */
    int  n;                         /* liste : nombre d'elements */
    char **item;                    /* liste : elements */
    unsigned char ro;               /* liste : lecture seule (pas de choix) */
};

struct dlg {
    char *title;
    int  h, w;                      /* taille, cadre et ombre non comprise */
    int  sep;                       /* rangee du trait au-dessus des boutons, ou 0 */
    struct dctl *c;
    int  nc;
    int  focus;                     /* element actif */
    int  def;                       /* bouton par defaut (RETURN) */
    int  cancel;                    /* bouton Annuler (RUN/STOP) */
    int  (*hook)(struct dlg *d, int ev, int i);
};

/* Evenements transmis au hook ; il rend 1 pour fermer la boite */
#define DE_ENTER  1                 /* RETURN, ou bouton i actionne */
#define DE_MOVE   2                 /* l'element choisi de la liste i a change */

int  dlg_run(struct dlg *d);        /* rend l'indice du bouton, ou d->cancel */
void dlg_fset(struct dctl *c, char *s); /* change le texte d'un champ */

/* ------------------------------------------------------------ mnu.c */
extern int (*mnu_enabled)(int cmd);
int  mnu_run(int first);            /* rend une commande C_*, ou C_NONE */
void mnu_bar(int sel, int hot);     /* dessine la barre de menus */
int  mnu_alt(int code);             /* C=+lettre : indice du menu, ou -1 */

/* ------------------------------------------------------------ fdl.c */
/* Un nom complet est "lecteur:nom", par exemple "8:lettre" */
#define NAMELEN  20
int  fdl_open(char *out);           /* 1 : nom complet du fichier dans out */
int  fdl_saveas(char *cur, char *out);

/* ------------------------------------------------------------ fio.c */
#define FIO_OK      0
#define FIO_NOFILE  1
#define FIO_NOMEM   2
#define FIO_ERR     3
#define FIO_VERIFY  4

int  fio_load(char *full);
int  fio_save(char *full);
int  fio_exists(char *full);
int  fio_split(char *full, char *name);     /* rend le lecteur, nom dans name */
int  fio_status(int dev);                    /* code d'erreur du lecteur */
extern char fio_msg[48];                    /* dernier message du lecteur */

/* ------------------------------------------------- Codes de touches */
/*
 * Le code d'une touche est l'octet rendu par GETIN. Les tables du
 * KERNAL donnent les touches seules et avec Maj ; kbd.c remplace les
 * tables de CTRL et de C= par les siennes, pour que chaque combinaison
 * ait un code distinct (voir kbd.c). Codes au-dessus de 255 : evenements
 * qui ne viennent pas du tampon clavier.
 */
#define CTRL(c)   (0xE0 | ((c) & 0x1F))     /* CTRL+lettre : $E1-$FA */

#define K_UP      0x91              /* CRSR haut (Maj+CRSR bas) */
#define K_DOWN    0x11
#define K_LEFT    0x9D              /* CRSR gauche (Maj+CRSR droite) */
#define K_RIGHT   0x1D
#define K_HOME    0x13              /* HOME : debut de la rangee */
#define K_END     0x93              /* CLR (Maj+HOME) : fin de la rangee */
#define K_PGUP    0x87              /* F5 */
#define K_PGDN    0x88              /* F7 */
#define K_INS     CTRL('I')         /* insertion / remplacement */
#define K_DEL     0x94              /* INST (Maj+DEL) : efface a droite */
#define K_BKSP    0x14              /* DEL : efface a gauche */
#define K_CLEFT   0x06              /* CTRL+Maj+CRSR droite */
#define K_CRIGHT  0xFC              /* CTRL+CRSR droite */
#define K_CHOME   0xFB              /* CTRL+HOME : debut du texte */
#define K_CEND    0x04              /* CTRL+CLR : fin du texte */
#define K_CUP     0x07              /* CTRL+Maj+CRSR bas */
#define K_CDOWN   0xFD              /* CTRL+CRSR bas */
#define K_CBKSP   0xFE              /* CTRL+DEL : mot precedent */
#define K_CDEL    0x0A              /* CTRL+INST : mot suivant */

#define K_F1      0x85
#define K_F3      0x86
#define K_F8      0x8C              /* Maj+F7 : barre de menus */
#define K_TAB     0x5F              /* <- : element suivant (boites) */
#define K_STAB    0x1B              /* Maj+<- : element precedent */
#define K_ENTER   0x0D
#define K_ESC     0x03              /* RUN/STOP */
#define K_ALTTAP  0x100             /* C= appuye puis relache seul */

/* ------------------------------------------------------- Commandes */
enum {
    C_NONE = 0,
    C_LEFT, C_RIGHT, C_UP, C_DOWN, C_HOME, C_END, C_PGUP, C_PGDN,
    C_TOP, C_BOTTOM, C_WLEFT, C_WRIGHT, C_PARUP, C_PARDOWN,
    C_BKSP, C_DEL, C_WBKSP, C_WDEL, C_ENTER, C_INS, C_ESC,
    C_SELALL, C_COPY, C_CUT, C_PASTE, C_FIND, C_FINDNEXT,
    C_SAVE, C_OPEN, C_NEW, C_QUIT, C_UNDO, C_REDO, C_ABOUT,
    C_SAVEAS, C_REPLACE, C_KEYS, C_CLEAR, C_MENU
};

#endif
