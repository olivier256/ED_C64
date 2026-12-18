/*
 * mnu.c - Barre de menus et menus deroulants, facon EDIT
 *
 * La barre occupe la rangee 0. C= seul (appuye puis relache) ou F8
 * l'active, comme Alt ou F10 dans EDIT : les lettres d'acces
 * s'allument, CRSR gauche/droite changent de menu, RETURN, CRSR bas ou
 * la lettre d'acces le deroulent. Dans un menu : CRSR haut/bas
 * choisissent, RETURN ou la lettre d'acces executent, CRSR gauche/droite
 * passent au menu voisin, RUN/STOP ou C= referment tout.
 * C=+lettre ouvre directement un menu.
 *
 * mnu_run() rend la commande choisie (C_*, voir ed.h) ; l'editeur
 * l'execute comme si on avait tape son raccourci. Les menus ne savent
 * rien de l'editeur : ils redessinent le fond par ui_paint() et
 * demandent a mnu_enabled() si une commande est disponible (sinon,
 * elle est grisee et ne peut pas etre choisie).
 *
 * Pour changer un menu, il suffit de modifier les tables ci-dessous :
 * '&' precede la lettre d'acces, un libelle nul est un trait.
 */

#include <string.h>
#include <ctype.h>
#include "ed.h"

struct mitem {
    char *label;
    char *key;                  /* raccourci affiche a droite */
    int  cmd;
    char *help;                 /* aide dans la barre d'etat */
};

struct menu {
    char *title;
    int  col;                   /* colonne du titre dans la barre */
    struct mitem *it;
    int  n;
};

static struct mitem m_file[] = {
    { "&Nouveau",              "Ctrl+N",     C_NEW,
      "Commence un nouveau document" },
    { "&Ouvrir...",            "Ctrl+O",     C_OPEN,
      "Charge un fichier existant" },
    { "&Enregistrer",          "Ctrl+S",     C_SAVE,
      "Enregistre le document sous son nom" },
    { "En&registrer sous...",  "Maj+Ctrl+S", C_SAVEAS,
      "Enregistre sous un autre nom" },
    { 0, 0, 0, 0 },
    { "&Quitter",              "Ctrl+Q",     C_QUIT,
      "Quitte ED et revient au BASIC" }
};

static struct mitem m_edit[] = {
    { "&Annuler",              "Ctrl+Z",     C_UNDO,
      "Annule la derniere modification" },
    { "&Refaire",              "Ctrl+Y",     C_REDO,
      "Refait ce qui a ete annule" },
    { 0, 0, 0, 0 },
    { "Co&uper",               "Ctrl+X",     C_CUT,
      "Coupe la selection" },
    { "&Copier",               "Ctrl+C",     C_COPY,
      "Copie la selection" },
    { "C&oller",               "Ctrl+V",     C_PASTE,
      "Insere le presse-papiers" },
    { "&Effacer",              "INST",       C_CLEAR,
      "Supprime la selection sans la copier" },
    { 0, 0, 0, 0 },
    { "&Tout selectionner",    "Ctrl+A",     C_SELALL,
      "Selectionne tout le texte" }
};

static struct mitem m_search[] = {
    { "&Chercher...",          "Ctrl+F",     C_FIND,
      "Cherche le texte specifie" },
    { "&Poursuivre la recherche", "F3",      C_FINDNEXT,
      "Cherche l'occurrence suivante" },
    { "&Remplacer...",         "Ctrl+H",     C_REPLACE,
      "Remplace un texte par un autre" }
};

static struct mitem m_help[] = {
    { "&Clavier",              "F1",         C_KEYS,
      "Liste des raccourcis clavier" },
    { 0, 0, 0, 0 },
    { "&A propos de...",       "Ctrl+P",     C_ABOUT,
      "Version d'ED et memoire utilisee" }
};

#define NITEMS(a) (sizeof(a) / sizeof(a[0]))

static struct menu menus[] = {
    { "&Fichier",   1,  m_file,   NITEMS(m_file)   },
    { "&Edition",   10, m_edit,   NITEMS(m_edit)   },
    { "&Recherche", 19, m_search, NITEMS(m_search) },
    { "&Aide",      33, m_help,   NITEMS(m_help)   }
};
#define NMENU NITEMS(menus)

static int all_enabled(int cmd)
{
    return cmd != 0;
}

int (*mnu_enabled)(int cmd) = all_enabled;

/* Lettre d'acces d'un libelle (majuscule), 0 s'il n'y en a pas */
static int hotkey(char *s)
{
    for (; *s; s++)
        if (*s == '&' && s[1])
            return toupper((unsigned char)s[1]);
    return 0;
}

/* Longueur affichee (sans le '&') */
static int dlen(char *s)
{
    int n = 0;

    for (; *s; s++)
        if (*s != '&') n++;
    return n;
}

/* Barre de menus ; sel : menu en surbrillance (-1 : aucun) ;
   hot : lettres d'acces allumees (barre active) */
void mnu_bar(int sel, int hot)
{
    int i, a;

    scr_fill(MROW, 0, SCOLS, ' ', A_MENU);
    for (i = 0; i < (int)NMENU; i++) {
        a = (i == sel) ? A_MSEL : A_MENU;
        scr_fill(MROW, menus[i].col, dlen(menus[i].title) + 2, ' ', a);
        scr_hot(MROW, menus[i].col + 1, menus[i].title, a,
                hot ? (i == sel ? A_MSELH : A_MHOT) : 0);
    }
}

/* C=+lettre ($A1-$BA, voir kbd.c) : indice du menu, ou -1 */
int mnu_alt(int code)
{
    int i, c;

    if (code < 0xA1 || code > 0xBA) return -1;
    c = toupper(code - 0xA0 + 0x40);    /* la lettre */
    for (i = 0; i < (int)NMENU; i++)
        if (hotkey(menus[i].title) == c)
            return i;
    return -1;
}

/* Geometrie du menu deroulant m */
static void geom(int m, int *x, int *w)
{
    struct menu *M = menus + m;
    int i, ml = 0, mk = 0, k;

    for (i = 0; i < M->n; i++)
        if (M->it[i].label) {
            k = dlen(M->it[i].label);
            if (k > ml) ml = k;
            k = strlen(M->it[i].key);
            if (k > mk) mk = k;
        }
    *w = ml + mk + 6;                       /* cadre, marges, ecart */
    *x = M->col;
    if (*x + *w + 1 > SCOLS) *x = SCOLS - *w - 1;
}

static void draw_drop(int m, int sel)
{
    struct menu *M = menus + m;
    struct mitem *it;
    int x, w, i, r, a, ok;

    geom(m, &x, &w);
    scr_box(MROW + 1, x, M->n + 2, w, A_MENU);
    for (i = 0; i < M->n; i++) {
        it = M->it + i;
        r = MROW + 2 + i;
        if (!it->label) {                   /* trait */
            scr_fill(r, x, w, G_H, A_MENU);
            scr_fill(r, x, 1, G_LT, A_MENU);
            scr_fill(r, x + w - 1, 1, G_RT, A_MENU);
            continue;
        }
        ok = mnu_enabled(it->cmd);
        if (i == sel) a = ok ? A_MSEL : A_MSDIS;
        else a = ok ? A_MENU : A_MDIS;
        scr_fill(r, x + 1, w - 2, ' ', a);
        scr_hot(r, x + 2, it->label, a, ok ? (i == sel ? A_MSELH : A_MHOT) : 0);
        scr_puts(r, x + w - 2 - strlen(it->key), it->key, a);
    }
    scr_shadow(MROW + 1, x, M->n + 2, w);
}

/* Element suivant (dir = 1) ou precedent (-1), en sautant les traits */
static int step(int m, int i, int dir)
{
    int n = menus[m].n, k;

    for (k = 0; k < n; k++) {
        i = (i + dir + n) % n;
        if (menus[m].it[i].label) return i;
    }
    return 0;
}

int mnu_run(int first)
{
    int m = first < 0 ? 0 : first, drop = first >= 0, sel = 0;
    int k, sh, i, h, pm = -1, pd = -1;
    struct mitem *it;

    for (;;) {
        scr_begin();
        if (m != pm || drop != pd) {    /* autre menu : on efface l'ancien */
            if (ui_paint) ui_paint();
            pm = m;
            pd = drop;
        }
        mnu_bar(m, 1);
        if (drop) {
            draw_drop(m, sel);
            it = menus[m].it + sel;
            st_hint(it->help);
        } else
            st_hint("RETURN=Menu  STOP=Annuler  CRSR=Suivant");
        scr_cursor(SROWS, 0);                   /* curseur cache */
        scr_flush();

        if (kbd_wait()) return C_NONE;          /* C= seul : on referme */
        k = kbd_get(&sh);

        if (k == K_ESC || k == K_F8) return C_NONE;
        if ((h = mnu_alt(k)) >= 0) {
            m = h;
            drop = 1;
            sel = 0;
            continue;
        }
        if (k == K_LEFT || k == K_RIGHT) {
            m = (m + (k == K_RIGHT ? 1 : NMENU - 1)) % NMENU;
            sel = 0;
            continue;
        }
        if (!drop) {
            if (k == K_ENTER || k == K_DOWN || k == K_UP) {
                drop = 1;
                sel = 0;
            } else if (printable(k)) {
                for (i = 0; i < (int)NMENU; i++)
                    if (hotkey(menus[i].title) == toupper(k)) {
                        m = i;
                        drop = 1;
                        sel = 0;
                    }
            }
            continue;
        }
        if (k == K_DOWN) sel = step(m, sel, 1);
        else if (k == K_UP) sel = step(m, sel, -1);
        else if (k == K_HOME) sel = step(m, menus[m].n - 1, 1);
        else if (k == K_END) sel = step(m, 0, -1);
        else if (k == K_ENTER) {
            it = menus[m].it + sel;
            if (mnu_enabled(it->cmd)) return it->cmd;
        } else if (printable(k)) {
            for (i = 0; i < menus[m].n; i++) {
                it = menus[m].it + i;
                if (it->label && hotkey(it->label) == toupper(k)) {
                    if (mnu_enabled(it->cmd)) return it->cmd;
                    sel = i;
                }
            }
        }
    }
}
