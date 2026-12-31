#!/usr/bin/env python3
"""Entrena `MicroRedMorfologica` (P4 · M2) y exporta sus pesos a JSON.

ENTRADA : tools/ragdoll_autotune/dataset_m1.json  (lo escribe autoajuste.gd)
SALIDA  : tools/ragdoll_autotune/micro_red_entrenada.json
          (para activarla: copiar a `MicroRedMorfologica.RUTA_PESOS`, i.e.
           `src/ragdoll/rig/micro_red_morfologica.json`)

Red: 8 -> 16 -> 6 con tanh (numpy, CPU).  Entrada NORMALIZADA igual que en
GDScript:
    x_i = descriptor[i] / DESC_REF[i] - 1      (DESC_REF = Shiba)
Salida (igual que en GDScript): la red aprende el AJUSTE respecto a la
referencia, asi que el Shiba recibe exactamente 1.0 (sus defaults):
    out_k = 1.0 + 0.55 * (tanh(z_k(x)) - tanh(z_k(0)))
(se clampa a 0.6 .. 1.5 en GDScript; 0.55 deja llegar al 1.5).

Las 6 salidas (ver `docs/ragdoll/micro_red_bolsillo.md` §8):
    [0] bajada    -> BAJADA_MARCHA / BAJADA_SPRINT   (m)   RagdollCharacter
    [1] agachado  -> ALTURA_AGACHADO                 (m)   RagdollCharacter
    [2] sonda     -> STEP_SONDA                      (m)   RagdollCharacter
    [3] paso_max  -> MAX_PASO                        (m)   RagdollCharacter
    [4] paso      -> PASO_FACTOR   (fraccion de pierna)    PoseSourceProcedural
    [5] duty      -> DUTY          (fraccion del ciclo)    PoseSourceProcedural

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
SALIDA = RAIZ / "tools" / "ragdoll_autotune" / "micro_red_entrenada.json"

N_IN, N_OC, N_OUT = 8, 16, 6
DESC_REF = np.array([1.6110405, 0.38595662, 0.4004822, 0.58874065,
                     0.7822503, 36.625, 1.054232, 1.0])
OUT_AMP = 0.55
L2 = 0.01
EPOCAS = 3000
LR = 0.02
REINICIOS = 12
SEMILLA = 1234
# Peso por salida en el MSE: `sonda` (2) es un SI/NO de 1.5 puntos en el
# score del banco (subir el escalon), pesa el doble; el resto igual. :v
W_SAL = np.array([1.0, 1.0, 2.0, 1.0, 1.0, 1.0])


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
    """Devuelve (H, Z, T, h0, z0, t0, O) con O = 1 + A*(T - t0)."""
    H = np.tanh(X @ red["w1"] + red["b1"])
    Z = H @ red["w2"] + red["b2"]
    T = np.tanh(Z)
    h0 = np.tanh(red["b1"])                       # capa oculta en x = 0
    z0 = h0 @ red["w2"] + red["b2"]               # salida en x = 0
    t0 = np.tanh(z0)
    O = 1.0 + OUT_AMP * (T - t0[None, :])
    return H, Z, T, h0, z0, t0, O


def perdida(red, X, Y, l2=L2):
    *_, O = forward(red, X)
    mse = float(np.mean(((O - Y) ** 2) * W_SAL) / W_SAL.mean())
    reg = float(np.sum(red["w1"] ** 2) + np.sum(red["w2"] ** 2))
    return mse + l2 * reg / len(X)


def adam(red, X, Y, epocas=EPOCAS, lr=LR):
    m = {k: np.zeros_like(v) for k, v in red.items()}
    v = {k: np.zeros_like(v) for k, v in red.items()}
    b1, b2, eps = 0.9, 0.999, 1e-8
    n = len(X)
    for t in range(1, epocas + 1):
        H, Z, T, h0, z0, t0, O = forward(red, X)
        g = {}
        dO = 2.0 * (O - Y) * W_SAL / (n * W_SAL.mean())   # dL/dO
        # --- camino de la entrada x:  O = 1 + A*(tanh(Z) - tanh(z0)) ------
        dZ = dO * OUT_AMP * (1.0 - T ** 2)         # (n, 6)
        g["w2"] = H.T @ dZ + 2.0 * L2 * red["w2"] / n
        g["b2"] = dZ.sum(axis=0)
        dH = (dZ @ red["w2"].T) * (1.0 - H ** 2)
        g["w1"] = X.T @ dH + 2.0 * L2 * red["w1"] / n
        g["b1"] = dH.sum(axis=0)
        # --- camino de la referencia (x = 0): h0 = tanh(b1), z0 = h0@w2+b2
        dz0 = -(dO.sum(axis=0)) * OUT_AMP * (1.0 - t0 ** 2)   # (6,)
        g["w2"] += np.outer(h0, dz0)
        g["b2"] += dz0
        dh0 = (dz0 @ red["w2"].T) * (1.0 - h0 ** 2)            # (16,)
        g["b1"] += dh0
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
    print("=== M2) ajuste del MLP 8->16->6 (ajuste respecto a la referencia) ===")
    print("cuerpos: %d  salida: %d" % (len(X), N_OUT))

    print("--- holdout (dejar un cuerpo fuera) ---")
    errores = []
    for i in range(len(X)):
        idx = [j for j in range(len(X)) if j != i]
        red, _ = entrenar(X[idx], Y[idx])
        *_, pred = forward(red, X[i:i + 1])
        err = float(np.max(np.abs(pred[0] - Y[i])))
        errores.append(err)
        print("  %-12s pred=%s  best=%s  err_max=%.3f" % (
            nombres[i], ["%.2f" % v for v in pred[0]], ["%.2f" % v for v in Y[i]], err))
    print("  LOO error max: media=%.3f  peor=%.3f" % (
        sum(errores) / len(errores), max(errores)))

    red, p = entrenar(X, Y)
    print("--- red final: perdida=%.5f ---" % p)
    *_, o = forward(red, X)
    for i in range(len(X)):
        print("  %-12s pred=%s  best=%s" % (
            nombres[i], ["%.3f" % v for v in o[i]], ["%.2f" % v for v in Y[i]]))
    datos = {
        "arquitectura": [N_IN, N_OC, N_OUT],
        "desc_ref": [float(v) for v in DESC_REF],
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
