/*
 * kbd.c - Clavier du C64 et table des raccourcis
 *
 * Le KERNAL lit le clavier sous interruption et range les codes dans
 * son tampon de 10 touches, que GETIN vide. Avec ses propres tables,
 * CTRL+S donnerait le meme code que HOME, CTRL+Q que CRSR bas, et
 * C=+lettre un caractere graphique. ED remplace donc les tables de Maj,
 * de CTRL, de C= et de leurs combinaisons par les siennes (ci-dessous),
 * et c64.s les choisit a chaque
 * frappe. Chaque combinaison utile a ainsi un code a elle :
 *
 *   CTRL+lettre        $E1-$FA (CTRL('A') a CTRL('Z'))
 *   C=+lettre          $A1-$BA (ouvre un menu, comme Alt+lettre)
 *   CTRL+HOME, CRSR, DEL, et avec Maj : debut/fin du texte, mots,
 *                      paragraphes (voir ed.h)
 *   C=+CRSR, HOME, F5, F7 (et Maj) : deplacement en selectionnant,
 *                      comme Maj+fleche sur PC (Maj sert deja a
 *                      choisir le sens des deux touches CRSR)
 *   <-                 Tab dans les boites ; Maj+<- : Maj+Tab
 *
 * C= appuye puis relache seul active la barre de menus, comme Alt
 * dans EDIT. Ces touches ne passent pas par le tampon : on surveille
 * l'etat des touches de controle ($028D) pendant l'attente.
 */

#include <string.h>
#include "ed.h"

extern unsigned char *kbd_tabs[8];      /* c64.s */
extern void kbd_hook(void);
extern void nmi_rti(void);
extern void irq_ram(void);

#define SHFLAG  (*(unsigned char *)0x028D)
#define NDX     (*(unsigned char *)0x00C6)
#define KEYD    ((unsigned char *)0x0277)       /* tampon clavier */
#define KEYLOG  (*(unsigned *)0x028F)
#define NMINV   (*(unsigned *)0x0318)
#define RPTFLG  (*(unsigned char *)0x028A)

#define KT_NORM ((unsigned char *)0xEB81)   /* table du KERNAL */

/* Codes de deplacement avec C= : rendus comme la touche simple,
   avec "shift" a 1 (selection) */
#define S_RIGHT 0x0C
#define S_DOWN  0x0F
#define S_HOME  0x10
#define S_PGUP  0x15
#define S_PGDN  0x16
#define S_LEFT  0x17
#define S_UP    0x18
#define S_END   0x19
#define X_SAVEAS 0x01                   /* CTRL+Maj+S */
#define X_REDO   0x02                   /* CTRL+Maj+Z */

/*
 * Les tables de decodage. Chacune donne le code de chacune des 64 touches
 * (plus une case "pas de touche"), dans l'ordre de la matrice du clavier,
 * le meme que les tables du KERNAL ($EB81 pour les touches seules) :
 *
 *   DEL    RETURN CRSR-> F7     F1     F3     F5     CRSR v
 *   3      W      A      4      Z      S      E      Maj g.
 *   5      R      D      6      C      F      T      X
 *   7      Y      G      8      B      H      U      V
 *   9      I      J      0      M      K      O      N
 *   +      P      L      -      .      :      @      ,
 *   livre  *      ;      HOME   Maj d. =      ^      /
 *   1      <-     CTRL   2      espace C=     Q      STOP
 *
 * $FF : la combinaison ne donne rien. La table de Maj est celle du
 * KERNAL, a quelques touches pres (voir ed.h pour les codes).
 */

/* Maj */
static unsigned char t_shft[65] = {
    0x94, 0x0D, 0x9D, 0x8C, 0x89, 0x8A, 0x8B, 0x91,
    0x23, 0xD7, 0xC1, 0x24, 0xDA, 0xD3, 0xC5, 0x01,
    0x25, 0xD2, 0xC4, 0x26, 0xC3, 0xC6, 0xD4, 0xD8,
    0x27, 0xD9, 0xC7, 0x28, 0xC2, 0xC8, 0xD5, 0xD6,
    0x29, 0xC9, 0xCA, 0x30, 0xCD, 0xCB, 0xCF, 0xCE,
    0xDB, 0xD0, 0xCC, 0xDD, 0x3E, 0x5B, 0xFF, 0x3C,
    0xFF, 0xC0, 0x5D, 0x93, 0x01, 0x3D, 0xDE, 0x3F,
    0x21, 0x1B, 0x04, 0x22, 0x20, 0x02, 0xD1, 0x03,
    0xFF
};

/* C= */
static unsigned char t_cbm[65] = {
    0xFF, 0x0D, 0x0C, 0x16, 0xFF, 0xFF, 0x15, 0x0F,
    0xFF, 0xB7, 0xA1, 0xFF, 0xBA, 0xB3, 0xA5, 0xFF,
    0xFF, 0xB2, 0xA4, 0xFF, 0xA3, 0xA6, 0xB4, 0xB8,
    0xFF, 0xB9, 0xA7, 0xFF, 0xA2, 0xA8, 0xB5, 0xB6,
    0xFF, 0xA9, 0xAA, 0xFF, 0xAD, 0xAB, 0xAF, 0xAE,
    0xFF, 0xB0, 0xAC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0x10, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xB1, 0x03,
    0xFF
};

/* C= et Maj */
static unsigned char t_cbmsh[65] = {
    0xFF, 0x0D, 0x17, 0xFF, 0xFF, 0xFF, 0xFF, 0x18,
    0xFF, 0xB7, 0xA1, 0xFF, 0xBA, 0xB3, 0xA5, 0xFF,
    0xFF, 0xB2, 0xA4, 0xFF, 0xA3, 0xA6, 0xB4, 0xB8,
    0xFF, 0xB9, 0xA7, 0xFF, 0xA2, 0xA8, 0xB5, 0xB6,
    0xFF, 0xA9, 0xAA, 0xFF, 0xAD, 0xAB, 0xAF, 0xAE,
    0xFF, 0xB0, 0xAC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0x19, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xB1, 0x03,
    0xFF
};

/* CTRL */
static unsigned char t_ctrl[65] = {
    0xFE, 0x0D, 0xFC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFD,
    0xFF, 0xF7, 0xE1, 0xFF, 0xFA, 0xF3, 0xE5, 0xFF,
    0xFF, 0xF2, 0xE4, 0xFF, 0xE3, 0xE6, 0xF4, 0xF8,
    0xFF, 0xF9, 0xE7, 0xFF, 0xE2, 0xE8, 0xF5, 0xF6,
    0xFF, 0xE9, 0xEA, 0xFF, 0xED, 0xEB, 0xEF, 0xEE,
    0xFF, 0xF0, 0xEC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0xFB, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xF1, 0x03,
    0xFF
};

/* CTRL et Maj */
static unsigned char t_ctrlsh[65] = {
    0x0A, 0x0D, 0x06, 0xFF, 0xFF, 0xFF, 0xFF, 0x07,
    0xFF, 0xFF, 0xFF, 0xFF, 0x02, 0x01, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0xFF, 0xFF, 0x04, 0xFF, 0xFF, 0xFF, 0xFF,
    0xFF, 0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x03,
    0xFF
};

static void make_tables(void)
{
    kbd_tabs[0] = KT_NORM;              /* touche seule : table du KERNAL */
    kbd_tabs[1] = t_shft;
    kbd_tabs[2] = t_cbm;
    kbd_tabs[3] = t_cbmsh;
    kbd_tabs[4] = kbd_tabs[6] = t_ctrl;     /* CTRL l'emporte sur C= */
    kbd_tabs[5] = kbd_tabs[7] = t_ctrlsh;
}

void kbd_init(void)
{
    make_tables();
    __asm__("sei");
    KEYLOG = (unsigned)kbd_hook;
    NMINV = (unsigned)nmi_rti;
    *(unsigned *)0xFFFA = (unsigned)nmi_rti;    /* NMI */
    *(unsigned *)0xFFFE = (unsigned)irq_ram;    /* IRQ */
    KERNAL_OFF();
    __asm__("cli");
    RPTFLG = 0x80;                      /* toutes les touches se repetent */
    NDX = 0;
}

void kbd_done(void)
{
    __asm__("sei");
    KERNAL_ON();
    KEYLOG = 0xEB48;
    NMINV = 0xFE47;
    __asm__("cli");
    RPTFLG = 0;
    NDX = 0;
}

/* GETIN, sans le KERNAL : premier code du tampon clavier, ou 0 */
static int getin(void)
{
    unsigned char k = 0, i, n;

    __asm__("sei");
    n = NDX;
    if (n) {
        k = KEYD[0];
        for (i = 1; i < n; i++)
            KEYD[i - 1] = KEYD[i];
        NDX = n - 1;
    }
    __asm__("cli");
    return k;
}

int kbd_pending(void)
{
    return NDX != 0;
}

/* --------------------------------------------------- C= tout seul */

static unsigned char cbm_held = 0, cbm_used = 0;

int kbd_altdown(void)
{
    return (SHFLAG & 2) != 0;
}

/* Rend 1 quand C= vient d'etre relache sans avoir servi a autre chose */
int kbd_alttap(void)
{
    if (SHFLAG & 2) {
        if (!cbm_held) {
            cbm_held = 1;
            cbm_used = 0;
        }
        if ((SHFLAG & 5) || NDX) cbm_used = 1;
        return 0;
    }
    if (cbm_held) {
        cbm_held = 0;
        if (!cbm_used && !NDX) return 1;
    }
    return 0;
}

/* Attend une touche (rend 0 : kbd_get la lira) ou C= seul (K_ALTTAP) */
int kbd_wait(void)
{
    while (!kbd_pending()) {
        if (kbd_alttap())
            return K_ALTTAP;
        scr_blink();
    }
    return 0;
}

int kbd_get(int *shift)
{
    int k;

    while (!NDX)
        scr_blink();
    if (cbm_held) cbm_used = 1;
    k = getin();
    *shift = 1;
    switch (k) {
    case S_RIGHT:  return K_RIGHT;
    case S_LEFT:   return K_LEFT;
    case S_DOWN:   return K_DOWN;
    case S_UP:     return K_UP;
    case S_HOME:   return K_HOME;
    case S_END:    return K_END;
    case S_PGUP:   return K_PGUP;
    case S_PGDN:   return K_PGDN;
    case X_SAVEAS: return CTRL('S');
    case X_REDO:   return CTRL('Z');
    }
    *shift = 0;
    return k;
}

/* Les deux octets bas de l'horloge du KERNAL : de quoi mesurer des
   durees de quelques secondes (la soustraction tient compte du tour) */
unsigned kbd_ticks(void)
{
    unsigned t;

    __asm__("sei");
    t = (*(unsigned char *)0xA1 << 8) | *(unsigned char *)0xA2;
    __asm__("cli");
    return t;
}

/* Caractere qui s'insere dans le texte (lettres, chiffres, signes) */
int printable(int k)
{
    return (k >= 0x20 && k <= 0x5F) || (k >= 0xC0 && k <= 0xDF);
}

struct kmap {
    int code;
    int cmd;
};

static struct kmap kmap[] = {
    { K_LEFT,    C_LEFT    },
    { K_RIGHT,   C_RIGHT   },
    { K_UP,      C_UP      },
    { K_DOWN,    C_DOWN    },
    { K_HOME,    C_HOME    },
    { K_END,     C_END     },
    { K_PGUP,    C_PGUP    },
    { K_PGDN,    C_PGDN    },
    { K_CHOME,   C_TOP     },
    { K_CEND,    C_BOTTOM  },
    { K_CLEFT,   C_WLEFT   },
    { K_CRIGHT,  C_WRIGHT  },
    { K_CUP,     C_PARUP   },
    { K_CDOWN,   C_PARDOWN },
    { K_BKSP,    C_BKSP    },
    { K_DEL,     C_DEL     },
    { K_CBKSP,   C_WBKSP   },
    { K_CDEL,    C_WDEL    },
    { K_ENTER,   C_ENTER   },
    { K_INS,     C_INS     },
    { K_ESC,     C_ESC     },
    { CTRL('A'), C_SELALL  },
    { CTRL('C'), C_COPY    },
    { CTRL('X'), C_CUT     },
    { CTRL('V'), C_PASTE   },
    { CTRL('F'), C_FIND    },
    { CTRL('G'), C_FINDNEXT},
    { CTRL('S'), C_SAVE    },       /* CTRL+Maj+S : enregistrer sous */
    { CTRL('O'), C_OPEN    },
    { CTRL('N'), C_NEW     },
    { CTRL('Q'), C_QUIT    },
    { CTRL('Z'), C_UNDO    },       /* CTRL+Maj+Z : refaire */
    { CTRL('Y'), C_REDO    },
    { CTRL('P'), C_ABOUT   },
    { CTRL('H'), C_REPLACE },
    { K_F3,      C_FINDNEXT},       /* comme EDIT */
    { K_F1,      C_KEYS    },
    { K_F8,      C_MENU    },
    { K_ALTTAP,  C_MENU    },
    { 0, 0 }
};

int key_cmd(int code)
{
    struct kmap *k;

    for (k = kmap; k->code; k++)
        if (k->code == code)
            return k->cmd;
    return C_NONE;
}
