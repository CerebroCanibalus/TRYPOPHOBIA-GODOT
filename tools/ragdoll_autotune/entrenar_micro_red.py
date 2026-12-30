#!/usr/bin/env python3
"""Entrena `MicroRedMorfologica` (P4 · M2) y exporta sus pesos a JSON.

ENTRADA : tools/ragdoll_autotune/dataset_m1.json  (lo escribe autoajuste.gd)
SALIDA  : src/ragdoll/rig/micro_red_morfologica.json

Red: 8 -> 16 -> 6 con tanh (numpy, CPU).  Entrada NORMALIZADA igual que en
GDScript:
    x_i = descriptor[i] / DESC_REF[i] - 1      (DESC_REF = Shiba, M0)
Salida (igual que en GDScript):
    out_k = 1.05 + 0.45 * tanh(z_k)            (rango 0.6 .. 1.5)

Entrena con Adam + L2, varias reinicializaciones, semilla fija.
VALIDACION: holdout = dejar-un-cuerpo-fuera (LOO) sobre los cuerpos del
dataset: se entrena sin ese cuerpo y se predice su vector de escalas.

Uso:
    python tools/ragdoll_autotune/entrenar_micro_red.py
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np

RAIZ = Path(__file__).resolve().parents[2]
DATASET = RAIZ / "tools" / "ragdoll_autotune" / "dataset_m1.json"
SALIDA = RAIZ / "src" / "ragdoll" / "rig" / "micro_red_morfologica.json"

N_IN, N_OC, N_OUT = 8, 16, 6
DESC_REF = np.array([1.61, 0.386, 0.400, 0.589, 0.782, 36.6, 1.05, 1.0])
OUT_MID, OUT_AMP = 1.05, 0.45
L2 = 0.03
EPOCAS = 3000
LR = 0.02
REINICIOS = 12
SEMILLA = 1234


def normalizar(d):
    return np.array(d, dtype=np.float64) / DESC_REF - 1.0


def cargar():
    datos = json.loads(DATASET.read_text(encoding="utf-8"))
    mejores = datos["mejores"]
    X, Y, nombres = [], [], []
    for nombre in sorted(mejores.keys()):
        m = mejores[nombre]
        X.append(normalizar(m["descriptor"]))
        Y.append([float(v) for v in m["escalas"]])
        nombres.append(nombre)
    return np.array(X), np.array(Y), nombres


def init_red(rng):
    return {
        "w1": rng.uniform(-0.3, 0.3, (N_IN, N_OC)),
        "b1": np.zeros(N_OC),
        "w2": rng.uniform(-0.3, 0.3, (N_OC, N_OUT)),
        "b2": np.zeros(N_OUT),
    }


def forward(red, X):
    h = np.tanh(X @ red["w1"] + red["b1"])
    z = np.tanh(h @ red["w2"] + red["b2"])
    return h, z, OUT_MID + OUT_AMP * z


def perdida(red, X, Y, l2=L2):
    _, _, o = forward(red, X)
    mse = float(np.mean((o - Y) ** 2))
    reg = float(np.sum(red["w1"] ** 2) + np.sum(red["w2"] ** 2))
    return mse + l2 * reg / len(X)


def adam(red, X, Y, epocas=EPOCAS, lr=LR):
    m = {k: np.zeros_like(v) for k, v in red.items()}
    v = {k: np.zeros_like(v) for k, v in red.items()}
    b1, b2, eps = 0.9, 0.999, 1e-8
    n = len(X)
    for t in range(1, epocas + 1):
        h, z, o = forward(red, X)
        dout = 2.0 * (o - Y) / n
        dz = dout * OUT_AMP * (1.0 - z ** 2)
        g = {}
        g["w2"] = h.T @ dz + 2.0 * L2 * red["w2"] / n
        g["b2"] = dz.sum(axis=0)
        dh = (dz @ red["w2"].T) * (1.0 - h ** 2)
        g["w1"] = X.T @ dh + 2.0 * L2 * red["w1"] / n
        g["b1"] = dh.sum(axis=0)
        for k in red:
            m[k] = b1 * m[k] + (1 - b1) * g[k]
            v[k] = b2 * v[k] + (1 - b2) * (g[k] ** 2)
            mh = m[k] / (1 - b1 ** t)
            vh = v[k] / (1 - b2 ** t)
            red[k] -= lr * mh / (np.sqrt(vh) + eps)
    return red


def entrenar(X, Y):
    rng = np.random.default_rng(SEMILLA)
    mejor, mejor_p = None, float("inf")
    for _ in range(REINICIOS):
        red = init_red(rng)
        adam(red, X, Y)
        p = perdida(red, X, Y)
        if p < mejor_p:
            mejor_p, mejor = p, red
    return mejor, mejor_p


def main():
    X, Y, nombres = cargar()
    print("=== M2) ajuste del MLP 8->16->6 ===")
    print("cuerpos: %d  salida: %d" % (len(X), N_OUT))

    print("--- holdout (dejar un cuerpo fuera) ---")
    errores = []
    for i in range(len(X)):
        idx = [j for j in range(len(X)) if j != i]
        red, _ = entrenar(X[idx], Y[idx])
        _, _, pred = forward(red, X[i:i + 1])
        err = float(np.max(np.abs(pred[0] - Y[i])))
        errores.append(err)
        print("  %-12s pred=%s  best=%s  err_max=%.3f" % (
            nombres[i], ["%.2f" % v for v in pred[0]], ["%.2f" % v for v in Y[i]], err))
    print("  LOO error max: media=%.3f  peor=%.3f" % (
        sum(errores) / len(errores), max(errores)))

    red, p = entrenar(X, Y)
    print("--- red final: perdida=%.5f ---" % p)
    _, _, o = forward(red, X)
    for i in range(len(X)):
        print("  %-12s pred=%s" % (nombres[i], ["%.3f" % v for v in o[i]]))
    datos = {
        "arquitectura": [N_IN, N_OC, N_OUT],
        "desc_ref": [float(v) for v in DESC_REF],
        "out_mid": OUT_MID,
        "out_amp": OUT_AMP,
        "w1": [round(float(v), 6) for v in red["w1"].reshape(-1)],
        "b1": [round(float(v), 6) for v in red["b1"]],
        "w2": [round(float(v), 6) for v in red["w2"].reshape(-1)],
        "b2": [round(float(v), 6) for v in red["b2"]],
        "entrenado_con": {
            "dataset": "tools/ragdoll_autotune/dataset_m1.json",
            "cuerpos": nombres,
            "loo_error_max_medio": round(sum(errores) / len(errores), 4),
            "loo_error_max_peor": round(max(errores), 4),
            "l2": L2, "epocas": EPOCAS, "reinicios": REINICIOS, "semilla": SEMILLA,
        },
    }
    SALIDA.write_text(json.dumps(datos, indent=1), encoding="utf-8")
    print("escrito: %s (%d bytes)" % (SALIDA, SALIDA.stat().st_size))


if __name__ == "__main__":
    main()
