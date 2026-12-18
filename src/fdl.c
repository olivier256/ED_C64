/*
 * fdl.c - Boites "Ouvrir" et "Enregistrer sous", facon EDIT
 *
 * Ouvrir : nom du fichier (ou filtre, * au depart), lecteur en cours
 * et nom de la disquette, liste des fichiers SEQ de la disquette et
 * liste des lecteurs (8 a 11), qui remplace "Rep./Lecteur" : une
 * disquette de 1541 n'a pas de repertoires.
 * Enregistrer sous : la meme chose sans la liste des fichiers.
 *
 *   - Choisir un fichier dans la liste recopie son nom dans le champ.
 *   - RETURN sur un lecteur : on lit sa disquette.
 *   - Un nom avec * ou ? devient le filtre de la liste.
 *   - Sinon, le nom est le fichier choisi : fdl_open() et fdl_saveas()
 *     le rendent sous la forme "lecteur:nom".
 *
 * Le lecteur affiche (fd_dev) est garde d'une boite a l'autre. Un
 * lecteur absent ou une disquette illisible donnent une boite
 * d'erreur ; on reste alors ou l'on etait.
 */

#include <cbm.h>
#include <string.h>
#include "ed.h"

#define FDMAX   64                      /* fichiers dans la liste */
#define FNLEN   16                      /* nom CBM : 16 caracteres */
#define LFN_DIR 3                       /* fichier logique du repertoire */

static int fd_dev = 8;                  /* lecteur affiche */
static char fd_pat[FNLEN + 1] = "*";    /* filtre de la liste */
static char fd_disk[FNLEN + 1];         /* nom de la disquette */

/* Les noms sont ranges dans le trou du tampon de texte (buf_scratch),
   inutilise pendant que la boite est ouverte */
static char *files[FDMAX];
static int nfiles;

static char *drives[4] = { "8", "9", "10", "11" };

static char field[FNLEN + 1];           /* champ "Nom" */
static char path[SCOLS];                /* "Lecteur 8 : DISQUE" */
static char *fd_out;                    /* ou rendre le nom choisi */

/* Elements des boites (indices dans ctl[]) */
#define I_NAME  1                       /* champ du nom */
#define I_PATH  2                       /* lecteur et disquette */
#define I_FILES 4                       /* liste des fichiers (Ouvrir) */
#define I_DRV   6                       /* liste des lecteurs */

static struct dctl ctl[9];
static int is_open;                     /* boite Ouvrir (sinon Enregistrer sous) */

/* Filtre a la facon du DOS des lecteurs : * : tout le reste, ? : un caractere */
static int match(char *pat, char *s)
{
    for (; *pat; pat++, s++) {
        if (*pat == '*') return 1;
        if (!*s || (*pat != '?' && *pat != *s)) return 0;
    }
    return *s == 0;
}

static int wild(char *s)
{
    return strchr(s, '*') || strchr(s, '?');
}

/* Entier en decimal */
static void itos(int v, char *d)
{
    if (v >= 10) *d++ = (char)('0' + v / 10);
    *d++ = (char)('0' + v % 10);
    *d = 0;
}

static void make_path(void)
{
    strcpy(path, "Lecteur ");
    itos(fd_dev, path + strlen(path));
    strcat(path, " : ");
    strcat(path, fd_disk);
}

/* Lit le repertoire de la disquette du lecteur dev ; rend 0 si echec */
static int read_dir(int dev)
{
    struct cbm_dirent e;
    int r, max;
    unsigned cap;
    char *store = (char *)buf_scratch(&cap);

    st_hint("Lecture de la disquette...");
    scr_flush();
    if (fio_status(dev) < 0) return 0;
    KERNAL_ON();
    r = cbm_opendir(LFN_DIR, dev);
    KERNAL_OFF();
    if (r) {
        KERNAL_ON();
        cbm_closedir(LFN_DIR);
        KERNAL_OFF();
        return 0;
    }
    nfiles = 0;
    fd_disk[0] = 0;
    max = cap / (FNLEN + 1) < FDMAX ? cap / (FNLEN + 1) : FDMAX;
    for (;;) {
        KERNAL_ON();                    /* voir ed.h */
        r = cbm_readdir(LFN_DIR, &e);
        KERNAL_OFF();
        if (r) break;
        if (e.type == CBM_T_HEADER) {
            strcpy(fd_disk, e.name);
            continue;
        }
        if (e.type != CBM_T_SEQ || !match(fd_pat, e.name)) continue;
        if (nfiles < max) {
            files[nfiles] = store + nfiles * (FNLEN + 1);
            strcpy(files[nfiles], e.name);
            nfiles++;
        }
    }
    KERNAL_ON();
    cbm_closedir(LFN_DIR);
    KERNAL_OFF();
    if (fio_status(dev) >= 20) return 0;
    fd_dev = dev;
    return 1;
}

static void refresh_lists(void)
{
    make_path();
    ctl[I_FILES].n = nfiles;
    ctl[I_FILES].val = 0;
    ctl[I_FILES].top = 0;
    ctl[I_DRV].val = fd_dev - 8;
}

static void err_drive(int dev)
{
    static char *ok[1] = { "OK" };
    static char t[64];

    strcpy(t, "Lecteur ");
    itos(dev, t + strlen(t));
    strcat(t, " absent,\nou disquette illisible.");
    if (fio_msg[0] >= '0' && fio_msg[0] <= '9') {   /* message du lecteur */
        strcat(t, "\n\n");
        strncat(t, fio_msg, 30);
    }
    dlg_box("Erreur", t, ok, 1, 0, 0);
    if (ui_paint) ui_paint();
}

static int hook(struct dlg *d, int ev, int i)
{
    int dev;

    if (ev == DE_MOVE) {
        if (i == I_FILES && nfiles)
            dlg_fset(&ctl[I_NAME], files[ctl[I_FILES].val]);
        return 0;
    }
    if (d->focus == I_DRV) {            /* RETURN sur un lecteur */
        dev = 8 + ctl[I_DRV].val;
        if (!read_dir(dev)) {
            err_drive(dev);
            read_dir(fd_dev);
        }
        refresh_lists();
        return 0;
    }
    if (d->focus == I_FILES && nfiles)  /* RETURN sur un fichier */
        dlg_fset(&ctl[I_NAME], files[ctl[I_FILES].val]);
    if (!field[0]) return 0;
    if (wild(field)) {                  /* nouveau filtre */
        strcpy(fd_pat, field);
        if (!read_dir(fd_dev)) err_drive(fd_dev);
        refresh_lists();
        return 0;
    }
    itos(fd_dev, fd_out);
    strcat(fd_out, ":");
    strcat(fd_out, field);
    return 1;
}

static void cset(int i, int type, int row, int col, int w, int h, char *text)
{
    struct dctl *c = ctl + i;

    memset(c, 0, sizeof(*c));
    c->type = type;
    c->row = row;
    c->col = col;
    c->w = w;
    c->h = h;
    c->text = text;
}

/* La boite elle-meme ; init : texte du champ au depart */
static int run_box(char *title, char *init, char *out)
{
    struct dlg d;
    int r;

    if (!read_dir(fd_dev)) {
        err_drive(fd_dev);
        fd_disk[0] = 0;
        nfiles = 0;
    }
    fd_out = out;
    strncpy(field, init, FNLEN);
    field[FNLEN] = 0;

    memset(&d, 0, sizeof(d));
    d.title = title;
    d.c = ctl;
    d.w = 38;
    cset(0, DC_TEXT, 2, 2, 0, 0, "Nom :");
    cset(I_NAME, DC_EDIT, 2, 9, 26, 0, 0);
    ctl[I_NAME].buf = field;
    ctl[I_NAME].max = FNLEN;
    cset(I_PATH, DC_TEXT, 4, 2, 34, 0, path);
    if (is_open) {
        cset(3, DC_TEXT, 6, 3, 0, 0, "Fichiers");
        cset(I_FILES, DC_LIST, 7, 2, 22, 10, 0);
        ctl[I_FILES].item = files;
        cset(5, DC_TEXT, 6, 26, 0, 0, "Lecteur");
        cset(I_DRV, DC_LIST, 7, 26, 10, 10, 0);
        d.sep = 17;
    } else {
        cset(3, DC_TEXT, 6, 3, 0, 0, "");
        cset(I_FILES, DC_TEXT, 6, 3, 0, 0, "");
        cset(5, DC_TEXT, 6, 3, 0, 0, "Lecteur");
        cset(I_DRV, DC_LIST, 7, 2, 10, 6, 0);
        d.sep = 13;
    }
    ctl[I_DRV].item = drives;
    ctl[I_DRV].n = 4;
    cset(7, DC_BTN, 0, 0, 0, 0, "OK");
    cset(8, DC_BTN, 0, 0, 0, 0, "Annuler");
    d.h = d.sep + 3;
    d.nc = 9;
    d.def = 7;
    d.cancel = 8;
    d.focus = I_NAME;
    d.hook = hook;
    refresh_lists();
    r = dlg_run(&d);
    return r != d.cancel;
}

int fdl_open(char *out)
{
    is_open = 1;
    return run_box("Ouvrir", fd_pat, out);
}

int fdl_saveas(char *cur, char *out)
{
    char name[NAMELEN];

    is_open = 0;
    name[0] = 0;
    if (cur[0]) fd_dev = fio_split(cur, name);
    return run_box("Enregistrer sous", name, out);
}
