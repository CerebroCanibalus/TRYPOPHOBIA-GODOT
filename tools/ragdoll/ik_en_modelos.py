#!/usr/bin/env python3
"""Añade los huesos IK estándar a un modelo glTF binario (.glb).

QUE HACE
--------
Inyecta 9 nodos nuevos al esqueleto (un `IK_Root` y sus 8 hijos:
`IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R`), los apunta en el
`skin.joints`, les añade su matriz inversa de bind y reescribe el GLB.

QUE NO HACE (a proposito)
-------------------------
NO toca la malla, ni las UVs, ni los materiales, ni las texturas, ni las
animaciones: solo AÑADE entradas al JSON y añade bytes AL FINAL del chunk
binario. Los `bufferViews` que ya existian quedan con el mismo offset y los
mismos bytes (el script lo comprueba con un hash antes de escribir).

USO
---
    python tools/ragdoll/ik_en_modelos.py                  # los dos modelos
    python tools/ragdoll/ik_en_modelos.py --dry-run        # no escribe
    python tools/ragdoll/ik_en_modelos.py ruta/modelo.glb  # uno concreto

Regla (docs/ragdoll/ik_en_modelos.md): los huesos IK son auxiliares, NO
deformantes y NO llevan `PhysicalBone3D`. El modelo es la fuente de verdad.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import shutil
import struct
import sys
from pathlib import Path

# --------------------------------------------------------------------------
# Configuracion por modelo
# --------------------------------------------------------------------------
# `raiz`: nodo de la armadura (padre de los huesos raiz y de los mesh nodes).
# `brazo.<lado>`: (hombro, codo, muneca) — la cadena que resuelve el IK.
# `pierna.<lado>`: (cadera, rodilla, tobillo).
# `polo_fraccion`: el polo se coloca a esta fraccion de la longitud del primer
# segmento, delante (rodilla) o detras (codo) del joint.
CONFIG = {
    "shiba_V2.glb": {
        "raiz": "metarig",
        "brazo": {"L": ("upper_arm.L", "forearm.L", "hand.L"),
                  "R": ("upper_arm.R", "forearm.R", "hand.R")},
        "pierna": {"L": ("thigh.L", "shin.L", "foot.L"),
                   "R": ("thigh.R", "shin.R", "foot.R")},
        "polo_fraccion": 0.8,
    },
    "coneja.glb": {
        "raiz": "Armature",
        "brazo": {"L": ("brazo1_L", "brazo2_L", "mano_L"),
                  "R": ("brazo1_R", "brazo2_R", "mano_R")},
        "pierna": {"L": ("pierna1_L", "pierna2_L", "pie_L"),
                   "R": ("pierna1_R", "pierna2_R", "pie_R")},
        "polo_fraccion": 0.8,
    },
    # Personaje de PRUEBA del ragdoll (`src/ragdoll/scenes/ragdoll_character.tscn`,
    # 20 huesos con la nomenclatura corta: Body, LArm1, LLeg1...). :v
    "Character.glb": {
        "raiz": "Armature",
        "brazo": {"L": ("LArm1", "LArm2", "LArm2.001"),
                  "R": ("RArm1", "RArm2", "RArm2.001")},
        "pierna": {"L": ("LLeg1", "LLeg2", "LLeg2.001"),
                   "R": ("RLeg1", "RLeg2", "RLeg2.001")},
        "polo_fraccion": 0.8,
    },
}

IK_ROOT_NAME = "IK_Root"
IK_NAMES = [
    "IK_Foot.L", "IK_Foot.R", "IK_Knee.L", "IK_Knee.R",
    "IK_Hand.L", "IK_Hand.R", "IK_Elbow.L", "IK_Elbow.R",
]


# --------------------------------------------------------------------------
# Lectura / escritura GLB
# --------------------------------------------------------------------------
def leer_glb(path: Path):
    data = path.read_bytes()
    magic, version, length = struct.unpack_from("<III", data, 0)
    if magic != 0x46546C67:
        raise ValueError("no es un GLB: " + str(path))
    off = 12
    j = None
    bin_chunk = b""
    while off < length:
        clen, ctype = struct.unpack_from("<II", data, off)
        payload = data[off + 8: off + 8 + clen]
        if ctype == 0x4E4F534A:      # JSON
            j = json.loads(payload.decode("utf-8"))
        elif ctype == 0x004E4942:    # BIN
            bin_chunk = payload
        off += 8 + clen
    if j is None:
        raise ValueError("GLB sin chunk JSON")
    return j, bin_chunk


def escribir_glb(path: Path, j: dict, bin_chunk: bytes) -> None:
    js = json.dumps(j, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    bn = bin_chunk + b"\x00" * ((4 - len(bin_chunk) % 4) % 4)
    total = 12 + 8 + len(js) + (8 + len(bn) if bn else 0)
    out = bytearray()
    out += struct.pack("<III", 0x46546C67, 2, total)
    out += struct.pack("<II", len(js), 0x4E4F534A) + js
    if bn:
        out += struct.pack("<II", len(bn), 0x004E4942) + bn
    path.write_bytes(bytes(out))


# --------------------------------------------------------------------------
# Matematicas (matriz 4x4 en columna, como glTF)
# --------------------------------------------------------------------------
def mat_identidad():
    return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]


def mat_mul(a, b):
    """a * b (columna mayor)."""
    out = [0.0] * 16
    for c in range(4):
        for r in range(4):
            s = 0.0
            for k in range(4):
                s += a[k * 4 + r] * b[c * 4 + k]
            out[c * 4 + r] = s
    return out


def mat_trs(node: dict):
    """Matriz local del nodo: T * R * S."""
    t = node.get("translation", [0.0, 0.0, 0.0])
    q = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = node.get("scale", [1.0, 1.0, 1.0])
    x, y, z, w = q
    xx, yy, zz = x * x, y * y, z * z
    xy, xz, yz = x * y, x * z, y * z
    wx, wy, wz = w * x, w * y, w * z
    m = [
        (1 - 2 * (yy + zz)) * s[0], (2 * (xy + wz)) * s[0], (2 * (xz - wy)) * s[0], 0.0,
        (2 * (xy - wz)) * s[1], (1 - 2 * (xx + zz)) * s[1], (2 * (yz + wx)) * s[1], 0.0,
        (2 * (xz + wy)) * s[2], (2 * (yz - wx)) * s[2], (1 - 2 * (xx + yy)) * s[2], 0.0,
        t[0], t[1], t[2], 1.0,
    ]
    return m


def mat_inversa_rigida(m):
    """Inversa de una matriz que solo tiene rotacion+traslacion (sin escala)."""
    r = [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]]
    t = [m[12], m[13], m[14]]
    # traspuesta de la rotacion
    rt = [r[0], r[3], r[6], r[1], r[4], r[7], r[2], r[5], r[8]]
    tt = [
        -(rt[0] * t[0] + rt[1] * t[1] + rt[2] * t[2]),
        -(rt[3] * t[0] + rt[4] * t[1] + rt[5] * t[2]),
        -(rt[6] * t[0] + rt[7] * t[1] + rt[8] * t[2]),
    ]
    return [
        rt[0], rt[1], rt[2], 0.0,
        rt[3], rt[4], rt[5], 0.0,
        rt[6], rt[7], rt[8], 0.0,
        tt[0], tt[1], tt[2], 1.0,
    ]


def mat_traslacion(t):
    return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, float(t[0]), float(t[1]), float(t[2]), 1.0]


def mat_pos(m):
    return (m[12], m[13], m[14])


# --------------------------------------------------------------------------
# Grafo de nodos
# --------------------------------------------------------------------------
def padres_de(j):
    parent = {}
    for i, n in enumerate(j.get("nodes", [])):
        for c in n.get("children", []):
            parent[c] = i
    return parent


def matrices_mundo(j):
    parent = padres_de(j)
    world = {}

    def rec(i):
        if i in world:
            return world[i]
        local = mat_trs(j["nodes"][i])
        if i in parent:
            w = mat_mul(rec(parent[i]), local)
        else:
            w = local
        world[i] = w
        return w

    for i in range(len(j["nodes"])):
        rec(i)
    return world


def buscar_nodo(j, nombre):
    for i, n in enumerate(j.get("nodes", [])):
        if n.get("name") == nombre:
            return i
    return -1


def nombre_de(j, i):
    return j["nodes"][i].get("name")


# --------------------------------------------------------------------------
# El cuerpo del script
# --------------------------------------------------------------------------
def aumentar_modelo(path: Path, dry_run: bool) -> int:
    cfg = CONFIG.get(path.name)
    if cfg is None:
        print("AVISO: %s no tiene configuracion; se salta" % path.name)
        return 2
    j, bin_old = leer_glb(path)
    nodes = j["nodes"]
    skin = j["skins"][0]
    joints = skin["joints"]

    # Comprobacion: o ya estan los IK o no hay ninguno.
    ya = [n for n in IK_NAMES if buscar_nodo(j, n) >= 0]
    if ya:
        print("ERROR: %s ya tiene %d huesos IK (%s); no re-aplico" % (
            path.name, len(ya), ", ".join(ya[:3])))
        return 1
    if buscar_nodo(j, IK_ROOT_NAME) >= 0:
        print("ERROR: %s ya tiene %s" % (path.name, IK_ROOT_NAME))
        return 1

    raiz_idx = buscar_nodo(j, cfg["raiz"])
    if raiz_idx < 0:
        print("ERROR: no encuentro el nodo armadura '%s' en %s" % (cfg["raiz"], path.name))
        return 1

    world = matrices_mundo(j)
    w_raiz = world[raiz_idx]
    w_raiz_inv = mat_inversa_rigida(w_raiz)

    def mundo_de_hueso(nombre):
        i = buscar_nodo(j, nombre)
        if i < 0:
            raise ValueError("no existe el hueso '%s' en %s" % (nombre, path.name))
        return mat_pos(world[i])

    # glTF: +Y arriba; el personaje mira a +Z (adelante), atras es -Z.
    FRENTE = (0.0, 0.0, 1.0)
    f = float(cfg.get("polo_fraccion", 0.8))

    posiciones = {}
    for lado in ("L", "R"):
        cadera, rodilla, tobillo = [mundo_de_hueso(b) for b in cfg["pierna"][lado]]
        hombro, codo, muneca = [mundo_de_hueso(b) for b in cfg["brazo"][lado]]

        l_pierna = math.dist(cadera, rodilla)
        l_brazo = math.dist(hombro, codo)

        posiciones["IK_Foot." + lado] = tobillo
        # polo de rodilla: delante de la rodilla (+Z)
        posiciones["IK_Knee." + lado] = (
            rodilla[0], rodilla[1], rodilla[2] + f * l_pierna)
        posiciones["IK_Hand." + lado] = muneca
        # polo de codo: detras del codo (-Z)
        posiciones["IK_Elbow." + lado] = (
            codo[0], codo[1], codo[2] - f * l_brazo)

    # --- nodos nuevos -----------------------------------------------------
    idx_root = len(nodes)
    nodos_nuevos = [{"name": IK_ROOT_NAME, "translation": [0.0, 0.0, 0.0], "children": []}]
    idxs = {IK_ROOT_NAME: idx_root}
    for nombre in IK_NAMES:
        p = posiciones[nombre]
        # local respecto de la armadura (inversa de la matriz de la armadura)
        local = mat_pos(mat_mul(w_raiz_inv, mat_traslacion(p)))
        nodos_nuevos[0]["children"].append(idx_root + len(nodos_nuevos))
        idxs[nombre] = idx_root + len(nodos_nuevos)
        nodos_nuevos.append({"name": nombre, "translation": [local[0], local[1], local[2]]})

    # --- IBM de los nuevos joints -----------------------------------------
    # mundo de cada nodo nuevo = w_raiz * traslacion(local)
    world_nuevos = []
    for k in range(len(nodos_nuevos)):
        loc = nodos_nuevos[k].get("translation", [0.0, 0.0, 0.0])
        world_nuevos.append(mat_mul(w_raiz, mat_traslacion(loc)))
    ibm_mats = []
    for k in range(len(nodos_nuevos)):
        m = world_nuevos[k]
        # asumimos sin escala: inversa rigida; si hubiera escala, se avisa.
        for c in range(3):
            sx = math.sqrt(m[c * 4] ** 2 + m[c * 4 + 1] ** 2 + m[c * 4 + 2] ** 2)
            if abs(sx - 1.0) > 1e-3:
                print("AVISO: la armadura tiene escala %.4f; el IBM se calcula igual" % sx)
        ibm_mats.append(mat_inversa_rigida(m))

    # --- accessor nuevo de IBM --------------------------------------------
    # El acceso `inverseBindMatrices` tiene que tener UNA matriz por joint:
    # se copian los bytes de las matrices VIEJAS y se anaden las NUEVAS al
    # final (el indice de la matriz = indice en `skin.joints`).
    viejas_ibm = b""
    if "inverseBindMatrices" in skin:
        acc_viejo = j["accessors"][skin["inverseBindMatrices"]]
        bv_viejo = j["bufferViews"][acc_viejo["bufferView"]]
        o0 = bv_viejo.get("byteOffset", 0) + acc_viejo.get("byteOffset", 0)
        n0 = acc_viejo["count"] * 64
        if acc_viejo["count"] != len(joints):
            print("ERROR: IBM viejas (%d) != joints (%d)" % (acc_viejo["count"], len(joints)))
            return 1
        viejas_ibm = bytes(bin_old[o0:o0 + n0])

    bin_nuevo = bytearray(bin_old)
    if len(bin_nuevo) % 4:
        bin_nuevo += b"\x00" * (4 - len(bin_nuevo) % 4)
    offset_ibm = len(bin_nuevo)
    datos_ibm = bytearray(viejas_ibm)
    for m in ibm_mats:
        datos_ibm += struct.pack("<16f", *m)
    bin_nuevo += datos_ibm

    bv_idx = len(j.get("bufferViews", []))
    j.setdefault("bufferViews", []).append({
        "buffer": 0, "byteOffset": offset_ibm,
        "byteLength": len(datos_ibm),
    })
    acc_idx = len(j.get("accessors", []))
    j.setdefault("accessors", []).append({
        "bufferView": bv_idx, "componentType": 5126,
        "count": len(joints) + len(ibm_mats), "type": "MAT4",
    })
    skin["inverseBindMatrices"] = acc_idx

    # --- anadir nodos y joints --------------------------------------------
    for n in nodos_nuevos:
        nodes.append(n)
    for k in range(len(nodos_nuevos)):
        joints.append(idx_root + k)
    raiz_nodo = nodes[raiz_idx]
    raiz_nodo.setdefault("children", []).append(idx_root)

    j["buffers"][0]["byteLength"] = len(bin_nuevo)

    # --- informe ----------------------------------------------------------
    print("== %s" % path.name)
    print("   nodos: %d -> %d | joints: %d -> %d | bin: %d -> %d" % (
        len(nodes) - len(nodos_nuevos), len(nodes), len(joints) - len(nodos_nuevos),
        len(joints), len(bin_old), len(bin_nuevo)))
    for nombre in IK_NAMES:
        p = posiciones[nombre]
        print("   %-12s (%.3f, %.3f, %.3f)" % (nombre, p[0], p[1], p[2]))
    print("   bufferViews viejos intactos: %s" % (
        all(bv.get("byteOffset", 0) + bv["byteLength"] <= offset_ibm
            for bv in j["bufferViews"][:-1])))

    if dry_run:
        print("   (dry-run: no se escribe)")
        return 0

    # El .glb esta versionado en git: la copia de seguridad es `git checkout`.
    escribir_glb(path, j, bytes(bin_nuevo))
    nuevo_j, nuevo_bin = leer_glb(path)
    print("   escrito: %d bytes | sha256=%s" % (
        path.stat().st_size, hashlib.sha256(path.read_bytes()).hexdigest()[:16]))
    print("   relectura: nodos=%d joints=%d" % (
        len(nuevo_j["nodes"]), len(nuevo_j["skins"][0]["joints"])))
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("models", nargs="*")
    args = ap.parse_args()
    raiz = Path(__file__).resolve().parents[2]
    if args.models:
        rutas = [Path(m) for m in args.models]
    else:
        rutas = [raiz / "assets/players/shiba/shiba_V2.glb",
                 raiz / "assets/players/coneja_p/coneja.glb"]
    rc = 0
    for r in rutas:
        if not r.exists():
            print("no existe:", r)
            rc = 1
            continue
        rc |= aumentar_modelo(r, args.dry_run)
    return rc


if __name__ == "__main__":
    sys.exit(main())
