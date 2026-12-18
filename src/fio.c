/*
 * fio.c - Chargement et enregistrement verifie, sur disquette
 *
 * Un nom complet est "lecteur:nom" ("8:lettre"). Les fichiers sont des
 * fichiers sequentiels (SEQ) en PETSCII ; RETURN termine un paragraphe.
 *
 * Enregistrement sur, comme sous DOS :
 *   1. le texte est ecrit dans un fichier temporaire, ED-TMP ;
 *   2. ED-TMP est relu et compare octet par octet au texte en memoire ;
 *   3. seulement alors l'ancien fichier est supprime (S0:) et ED-TMP
 *      prend son nom (R0:).
 * Si l'ecriture ou la relecture echoue, l'original n'a pas ete touche.
 *
 * Le canal de commande (15) du lecteur recoit les commandes et donne
 * l'etat apres chaque operation : "00, OK,00,00", "62,FILE NOT
 * FOUND,00,00"... Un code de 20 ou plus est une erreur. Il reste ouvert
 * pendant toute une operation : le fermer fermerait aussi les fichiers
 * ouverts sur le meme lecteur.
 */

#include <cbm.h>
#include <string.h>
#include "ed.h"

#define LFN     2                       /* fichier de donnees */
#define CMD     15                      /* canal de commande */
#define TMPNAME "ed-tmp"

char fio_msg[48];

/*
 * Les routines cbm_* passent par le KERNAL : on le rend visible le temps
 * de l'appel (voir ed.h). Les noms et les tampons qu'on leur passe sont
 * tous en memoire basse, jamais en $E000.
 */
static unsigned char k_open(unsigned char lfn, unsigned char dev,
                            unsigned char sec, char *name)
{
    unsigned char r;

    KERNAL_ON();
    r = cbm_open(lfn, dev, sec, name);
    KERNAL_OFF();
    return r;
}

static void k_close(unsigned char lfn)
{
    KERNAL_ON();
    cbm_close(lfn);
    KERNAL_OFF();
}

static int k_read(unsigned char lfn, void *b, unsigned n)
{
    int r;

    KERNAL_ON();
    r = cbm_read(lfn, b, n);
    KERNAL_OFF();
    return r;
}

static int k_write(unsigned char lfn, void *b, unsigned n)
{
    int r;

    KERNAL_ON();
    r = cbm_write(lfn, b, n);
    KERNAL_OFF();
    return r;
}

/* "8:nom" -> 8 et "nom" ; sans lecteur : 8 */
int fio_split(char *full, char *name)
{
    char *p = strchr(full, ':');
    int dev = 0;

    if (!p) {
        strcpy(name, full);
        return 8;
    }
    for (; full < p; full++)
        if (*full >= '0' && *full <= '9')
            dev = dev * 10 + (*full - '0');
    strcpy(name, p + 1);
    return dev ? dev : 8;
}

/*
 * Le lecteur dev est-il branche ? On l'appelle sur le bus (LISTEN) et
 * on regarde s'il repond (bit 7 de l'etat du KERNAL). Lire le canal de
 * commande d'un lecteur absent pourrait bloquer le KERNAL, qui attend
 * alors une reponse qui ne viendra jamais.
 */
static int present(int dev)
{
    unsigned char st;

    KERNAL_ON();
    *(unsigned char *)0x90 = 0;         /* etat du KERNAL (ST) */
    cbm_k_listen(dev);
    cbm_k_second(0x6F);                 /* canal 15 */
    cbm_k_unlsn();
    st = cbm_k_readst();
    KERNAL_OFF();
    return (st & 0x80) == 0;
}

/* Ouvre le canal de commande ; rend 0 si le lecteur ne repond pas */
static int cmd_open(int dev)
{
    if (!present(dev) || k_open(CMD, dev, 15, "")) {
        k_close(CMD);
        strcpy(fio_msg, "lecteur absent");
        return 0;
    }
    return 1;
}

/* Lit l'etat sur le canal de commande ouvert : code (0 : bon), -1 si
   rien ne vient. Le message complet est garde dans fio_msg. */
static int status(void)
{
    int n;

    n = k_read(CMD, fio_msg, 40);
    if (n <= 0) {
        strcpy(fio_msg, "lecteur absent");
        return -1;
    }
    if (fio_msg[n - 1] == 13) n--;      /* RETURN final */
    fio_msg[n] = 0;
    if (fio_msg[0] < '0' || fio_msg[0] > '9') return -1;
    return (fio_msg[0] - '0') * 10 + (fio_msg[1] - '0');
}

/* Etat du lecteur, canal de commande ouvert puis referme */
int fio_status(int dev)
{
    int st;

    if (!cmd_open(dev)) return -1;
    st = status();
    k_close(CMD);
    return st;
}

/* Commande au lecteur (canal ouvert) : a + b + c ; rend l'etat */
static int dos_cmd(char *a, char *b, char *c)
{
    char t[48];

    strcpy(t, a);
    if (b) strcat(t, b);
    if (c) strcat(t, c);
    if (k_write(CMD, t, strlen(t)) < 0) return -1;
    return status();
}

/* Ouvre nom en lecture ou en ecriture (mode "r" ou "w"), canal de
   commande deja ouvert ; rend l'etat (le fichier est referme si erreur) */
static int open_seq(int dev, char *name, char *mode)
{
    char t[32];
    int st;

    strcpy(t, name);
    strcat(t, ",s,");
    strcat(t, mode);
    if (k_open(LFN, dev, 2, t)) {
        k_close(LFN);
        strcpy(fio_msg, "lecteur absent");
        return -1;
    }
    st = status();
    if (st >= 20 || st < 0) k_close(LFN);
    return st;
}

int fio_exists(char *full)
{
    char nm[NAMELEN];
    int dev = fio_split(full, nm), st;

    if (!nm[0] || !cmd_open(dev)) return 0;
    st = open_seq(dev, nm, "r");
    if (st >= 0 && st < 20) k_close(LFN);
    k_close(CMD);
    return (st >= 0 && st < 20) || st == 64;    /* 64 : pas un SEQ */
}

int fio_load(char *full)
{
    char nm[NAMELEN];
    int dev = fio_split(full, nm), st, r;
    unsigned n;
    unsigned char *p, one;

    if (!cmd_open(dev)) return FIO_ERR;
    st = open_seq(dev, nm, "r");
    if (st < 0 || st >= 20) {
        k_close(CMD);
        return st == 62 ? FIO_NOFILE : FIO_ERR;
    }
    buf_reset();
    r = FIO_OK;
    for (;;) {
        p = buf_gap(&n);
        if (n == 0) {                   /* plein : reste-t-il quelque chose ? */
            if (k_read(LFN, &one, 1) > 0) r = FIO_NOMEM;
            break;
        }
        if (n > 1024) n = 1024;
        st = k_read(LFN, p, n);
        if (st < 0) {
            r = FIO_ERR;
            break;
        }
        if (st == 0) break;
        buf_grow(st);
    }
    k_close(LFN);
    if (r == FIO_OK && status() >= 20) r = FIO_ERR;
    k_close(CMD);
    return r;
}

/* Ecrit tout le texte dans TMPNAME ; rend 1 si le lecteur dit OK */
static int write_tmp(int dev)
{
    pos_t p = 0;
    unsigned n;
    unsigned char *s;

    dos_cmd("s0:", TMPNAME, 0);         /* un reste d'une fois precedente */
    if (open_seq(dev, TMPNAME, "w") != 0) return 0;
    while (p < BLEN()) {
        s = buf_span(p, &n);
        if (n > 1024) n = 1024;
        if (k_write(LFN, s, n) != (int)n) {
            k_close(LFN);
            return 0;
        }
        p += n;
    }
    k_close(LFN);
    return status() < 20;
}

/* Relit TMPNAME et le compare au texte ; rend 1 s'il est identique */
static int verify_tmp(int dev)
{
    unsigned char t[64];
    pos_t p = 0;
    int n, i, ok = 1;

    if (open_seq(dev, TMPNAME, "r") != 0) return 0;
    for (;;) {
        n = k_read(LFN, t, sizeof(t));
        if (n < 0) { ok = 0; break; }
        if (n == 0) break;
        if (p + n > BLEN()) { ok = 0; break; }
        for (i = 0; i < n; i++)
            if (buf_at(p + i) != t[i]) ok = 0;
        if (!ok) break;
        p += n;
    }
    k_close(LFN);
    return ok && p == BLEN();
}

int fio_save(char *full)
{
    char nm[NAMELEN];
    int dev = fio_split(full, nm), r = FIO_OK;

    if (!cmd_open(dev)) return FIO_ERR;
    if (!write_tmp(dev)) {
        r = FIO_ERR;
        dos_cmd("s0:", TMPNAME, 0);
    } else if (!verify_tmp(dev)) {
        r = FIO_VERIFY;
        dos_cmd("s0:", TMPNAME, 0);
    } else {
        dos_cmd("s0:", nm, 0);          /* l'original, s'il existe */
        if (dos_cmd("r0:", nm, "=" TMPNAME) >= 20)
            r = FIO_ERR;
    }
    k_close(CMD);
    return r;
}
