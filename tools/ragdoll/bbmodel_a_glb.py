#!/usr/bin/env python3
"""Convierte un modelo de Blockbench (.bbmodel con armature + pesos) a un GLB
CON SKIN (esqueleto + malla + pesos + textura embebida).

POR QUE
-------
`shiba_V3.glb` (export de VoxelArc 0.1.0) trae la malla y los huesos pero
SIN `skins` ni `JOINTS_0/WEIGHTS_0`: Godot lo importa como un MeshInstance3D
estatico (0 Skeleton3D) y no se puede animar/posear. El `.bbmodel` del que
sale (`shiba_symmetric.bbmodel`) SI tiene los pesos: cada hueso
`armature_bone` guarda `vertex_weights` = {"<uuid6 de la malla>:<vNN>": peso}.

QUE HACE
--------
1. Copia el ESQUELETO del GLB plantilla (los huesos nodo a nodo: sus TRS e
   jerarquia son identicos a los del Shiba actual, comprobado) y los RENOMBRA
   a la nomenclatura canonica del proyecto (`hand.L`, `f_index.01.L`,
   `spine.003`, ...).
2. Reconstruye la MALLA desde el .bbmodel (caras trianguladas, UV de la
   textura, normales planas por cara) con JOINTS_0/WEIGHTS_0 de los pesos.
3. Calcula `skins[0]` (joints + inverseBindMatrices) y embebe la TEXTURA del
   bbmodel.
4. Estructura como el modelo canonico: UNA raiz `metarig` con hijos
   [malla, spine, neutral_bone] (Godot produce metarig -> Skeleton3D -> malla).

Lo que NO hace: huesos IK (eso es `tools/ragdoll/ik_en_modelos.py`, que se
ejecuta DESPUES sobre la salida) ni animaciones.

USO
---
    python tools/ragdoll/bbmodel_a_glb.py \
        --bbmodel assets/players/shiba/shiba_symmetric.bbmodel \
        --esqueleto assets/players/shiba/shiba_V3.glb \
        --salida /tmp/shiba_V2.glb
"""
from __future__ import annotations

import argparse
import base64
import json
import math
import re
import struct
import sys
from pathlib import Path

# Nombres canonicos (los que usan shiba_rig_config.tres / shiba_player.tscn).
# Se comprueba contra la lista real del modelo V2 al ejecutar.
SIN_LADO = {"spine", "head", "neutral_bone"}

# Lista esperada: los 68 nombres que usan shiba_rig_config.tres / shiba_player.tscn.
_SIN_LADO = ["spine", "spine.001", "spine.002", "spine.003", "spine.004",
             "spine.005", "head", "neutral_bone"]
_CON_LADO = ["breast", "foot", "forearm", "hand", "heel.02", "pelvis", "shin",
             "shoulder", "thigh", "toe", "upper_arm"]
_DEDOS = ["f_index.01", "f_index.02", "f_index.03",
          "f_middle.01", "f_middle.02", "f_middle.03",
          "f_pinky.01", "f_pinky.02", "f_pinky.03",
          "f_ring.01", "f_ring.02", "f_ring.03",
          "palm.01", "palm.02", "palm.03", "palm.04",
          "thumb.01", "thumb.02", "thumb.03"]
ESPERADOS = set(_SIN_LADO) \
    | {"%s.%s" % (b, l) for b in _CON_LADO for l in ("L", "R")} \
    | {"%s.%s" % (b, l) for b in _DEDOS for l in ("L", "R")}


# Mallas del bbmodel que NO van al GLB. `Cube.011` (161 verts, uuid 36a69a89)
# es la CAPA: en el V2 viejo era el nodo `capa.001` (161 verts, `mesh Cube.011`)
# y estaba oculta por override de escena; va a volver como SoftBody3D, no como
# malla skinneada (sus pesos eran neutral_bone/breast/thigh). :v
MALLAS_EXCLUIDAS = {"Cube.011"}


def canonico(nombre_v3: str) -> str:
    n = nombre_v3
    if n in ("spine", "head", "neutral_bone", "metarig"):
        return n
    m = re.match(r"^spine(\d{3})$", n)
    if m:
        return "spine." + m.group(1)
    if n[-1] in "LR":
        base, lado = n[:-1], n[-1]
        m = re.match(r"^(.*?)(\d{2})$", base)
        if m:
            return "%s.%s.%s" % (m.group(1), m.group(2), lado)
        return "%s.%s" % (base, lado)
    return n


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
        if ctype == 0x4E4F534A:
            j = json.loads(payload.decode("utf-8"))
        elif ctype == 0x004E4942:
            bin_chunk = payload
        off += 8 + clen
    return j, bin_chunk


def escribir_glb(path: Path, j: dict, bin_chunk: bytes) -> None:
    js = json.dumps(j, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    bn = bytes(bin_chunk) + b"\x00" * ((4 - len(bin_chunk) % 4) % 4)
    total = 12 + 8 + len(js) + (8 + len(bn) if bn else 0)
    out = bytearray()
    out += struct.pack("<III", 0x46546C67, 2, total)
    out += struct.pack("<II", len(js), 0x4E4F534A) + js
    if bn:
        out += struct.pack("<II", len(bn), 0x004E4942) + bn
    path.write_bytes(bytes(out))


def mat_identidad():
    return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]


def mat_mul(a, b):
    out = [0.0] * 16
    for c in range(4):
        for r in range(4):
            s = 0.0
            for k in range(4):
                s += a[k * 4 + r] * b[c * 4 + k]
            out[c * 4 + r] = s
    return out


def mat_trs(node: dict):
    t = node.get("translation", [0.0, 0.0, 0.0])
    q = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = node.get("scale", [1.0, 1.0, 1.0])
    x, y, z, w = q
    xx, yy, zz = x * x, y * y, z * z
    xy, xz, yz = x * y, x * z, y * z
    wx, wy, wz = w * x, w * y, w * z
    return [
        (1 - 2 * (yy + zz)) * s[0], (2 * (xy + wz)) * s[0], (2 * (xz - wy)) * s[0], 0.0,
        (2 * (xy - wz)) * s[1], (1 - 2 * (xx + zz)) * s[1], (2 * (yz + wx)) * s[1], 0.0,
        (2 * (xz + wy)) * s[2], (2 * (yz - wx)) * s[2], (1 - 2 * (xx + yy)) * s[2], 0.0,
        t[0], t[1], t[2], 1.0,
    ]


def mat_inversa_rigida(m):
    # Matriz COLUMN-MAJOR: col0=(m0,m1,m2) col1=(m4,m5,m6) col2=(m8,m9,m10)
    # t=(m12,m13,m14). OJO (medido): la traslacion de la inversa es
    # `-R^T * t`, y (R^T * t)[r] usa la FILA r de R^T = la COLUMNA r de R.
    # Con la transpuesta metida en las columnas (rt) esto es `rt` leida por
    # filas: antes se mezclaba y los brazos salian "explotados". :v
    r = [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]]
    t = [m[12], m[13], m[14]]
    rt = [r[0], r[3], r[6], r[1], r[4], r[7], r[2], r[5], r[8]]
    tt = [
        -(m[0] * t[0] + m[1] * t[1] + m[2] * t[2]),
        -(m[4] * t[0] + m[5] * t[1] + m[6] * t[2]),
        -(m[8] * t[0] + m[9] * t[1] + m[10] * t[2]),
    ]
    return [
        rt[0], rt[1], rt[2], 0.0,
        rt[3], rt[4], rt[5], 0.0,
        rt[6], rt[7], rt[8], 0.0,
        tt[0], tt[1], tt[2], 1.0,
    ]


def v_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def v_norm(a):
    l = math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])
    if l < 1e-12:
        return (0.0, 0.0, 1.0)
    return (a[0] / l, a[1] / l, a[2] / l)


def normal_poligono(puntos):
    """Newell: normal robusta de un poligono (tambien quads)."""
    nx = ny = nz = 0.0
    n = len(puntos)
    for i in range(n):
        a = puntos[i]
        b = puntos[(i + 1) % n]
        nx += (a[1] - b[1]) * (a[2] + b[2])
        ny += (a[2] - b[2]) * (a[0] + b[0])
        nz += (a[0] - b[0]) * (a[1] + b[1])
    return v_norm((nx, ny, nz))


def convertir(bbmodel: Path, esqueleto: Path, salida: Path,
              textura: Path | None = None,
              excluir: set[str] | None = None) -> int:
    bb = json.loads(bbmodel.read_text(encoding="utf-8"))
    elementos = bb["elements"]
    huesos_bb = [e for e in elementos if e.get("type") == "armature_bone"]
    mallas_bb = [e for e in elementos if e.get("type") == "mesh"]
    if excluir is None:
        excluir = MALLAS_EXCLUIDAS
    fuera = [m["name"] for m in mallas_bb if m["name"] in excluir]
    mallas_bb = [m for m in mallas_bb if m["name"] not in excluir]
    print("mallas excluidas: %s | quedan %d" % (fuera, len(mallas_bb)))
    res = bb.get("resolution", {"width": 256, "height": 256})
    res_u = float(res["width"])
    res_v = float(res["height"])
    UNIDADES = 16.0  # 16 px de Blockbench = 1 metro (medido contra el V2)

    # ---- pesos: (uuid6 de malla, vNN) -> [(nombre_v3 del hueso, peso)] ----
    pesos: dict = {}
    for h in huesos_bb:
        for clave, w in (h.get("vertex_weights") or {}).items():
            mu, vk = clave.split(":")
            pesos.setdefault((mu, vk), []).append((h["name"], float(w)))

    # ---- esqueleto: nodos del GLB plantilla ----
    js_t, _ = leer_glb(esqueleto)
    nodos_t = js_t["nodes"]
    nodos_todos_nombres = [n.get("name") for n in nodos_t]
    padre = {}
    for i, n in enumerate(nodos_t):
        for c in n.get("children", []):
            padre[c] = i
    idx_por_nombre = {}
    for i, n in enumerate(nodos_t):
        idx_por_nombre.setdefault(n.get("name"), i)
    i_spine = idx_por_nombre["spine"]
    i_neutral = idx_por_nombre.get("neutral_bone", -1)

    # huesos = todos los nodos con nombre de hueso (1..68 en la plantilla V3);
    # node 0 y el nodo con `mesh` son los 'metarig' de Blockbench.
    idx_malla = -1
    for i, n in enumerate(nodos_t):
        if "mesh" in n:
            idx_malla = i
    idx_huesos = sorted(
        i for i, n in enumerate(nodos_t)
        if i != 0 and i != idx_malla and n.get("name") not in (None, "metarig"))
    print("huesos en la plantilla: %d (malla en nodo %d)" % (len(idx_huesos), idx_malla))
    if len(idx_huesos) != 68:
        raise SystemExit("ERROR: esperaba 68 huesos, hay %d" % len(idx_huesos))

    # nombres canonicos
    nombre_canon = {}
    for i in idx_huesos:
        nombre_canon[i] = canonico(nodos_t[i].get("name"))
    # comprobar unicos y contra la lista canonica del proyecto
    if len(set(nombre_canon.values())) != len(idx_huesos):
        raise SystemExit("ERROR: nombres canonicos repetidos")
    faltan = ESPERADOS - set(nombre_canon.values())
    sobran = set(nombre_canon.values()) - ESPERADOS
    if faltan or sobran:
        raise SystemExit("ERROR: nombres canonicos no coinciden. faltan=%s sobran=%s" % (
            sorted(faltan), sorted(sobran)))
    # mapa nombre_v3 -> indice de joint (posicion en skin.joints)
    n3_a_joint = {}
    for k, i in enumerate(idx_huesos):
        n3_a_joint[nodos_t[i].get("name")] = k

    # matrices globales de reposo
    mundo = {}

    def rec(i):
        if i in mundo:
            return mundo[i]
        loc = mat_trs(nodos_t[i])
        p = padre.get(i)
        w = mat_mul(rec(p), loc) if p is not None else loc
        mundo[i] = w
        return w

    for i in range(len(nodos_t)):
        rec(i)
    ibm = [mat_inversa_rigida(mundo[i]) for i in idx_huesos]

    # ---- malla desde el bbmodel ----
    pos = []      # float x3
    nrm = []      # float x3
    uv = []       # float x2
    joints = []   # 4 bytes
    weights = []  # 4 float
    sin_peso = 0
    for m in mallas_bb:
        mu = m["uuid"][:6]
        vs = m["vertices"]
        for f in m["faces"].values():
            claves = f["vertices"]
            pts = [tuple(vs[k]) for k in claves]
            n = normal_poligono(pts)
            uvs = f.get("uv") or {}
            # abanico desde el corner 0 (triangulos o quads)
            for t in range(1, len(claves) - 1):
                for c in (0, t, t + 1):
                    k = claves[c]
                    p = vs[k]
                    pos.extend((p[0] / UNIDADES, p[1] / UNIDADES, p[2] / UNIDADES))
                    nrm.extend(n)
                    u = uvs.get(k, [0.0, 0.0])
                    uv.extend((u[0] / res_u, u[1] / res_v))
                    ws = pesos.get((mu, k), [])
                    if not ws:
                        sin_peso += 1
                    pares = sorted(((n3_a_joint[b], w) for b, w in ws),
                                   key=lambda x: -x[1])[:4]
                    tot = sum(w for _, w in pares)
                    if tot <= 0.0:
                        pares = [(0, 1.0)]
                        tot = 1.0
                    js4 = [0, 0, 0, 0]
                    ws4 = [0.0, 0.0, 0.0, 0.0]
                    for q, (ji, w) in enumerate(pares):
                        js4[q] = ji
                        ws4[q] = w / tot
                    joints.extend(js4)
                    weights.extend(ws4)

    nverts = len(pos) // 3
    print("malla: %d vertices (%d triangulos), sin peso: %d" % (
        nverts, nverts // 3, sin_peso))

    # ---- textura: la del bbmodel, o la que se pase por `--textura` ----
    if textura is not None:
        png = textura.read_bytes()
        print("textura: %s (%d bytes)" % (textura.name, len(png)))
    else:
        tex = bb["textures"][0]
        src = tex.get("source", "")
        if src.startswith("data:"):
            png = base64.b64decode(src.split(",", 1)[1])
        else:
            png = (bbmodel.parent / src).read_bytes()
        print("textura: %s (%d bytes)" % (tex.get("name"), len(png)))

    # ---- construir GLB ----
    bin_buf = bytearray()
    bvistas = []
    accesos = []

    def anadir_vista(datos: bytes, target=None):
        while len(bin_buf) % 4:
            bin_buf.append(0)
        off = len(bin_buf)
        bin_buf.extend(datos)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(datos)}
        if target is not None:
            bv["target"] = target
        bvistas.append(bv)
        return len(bvistas) - 1

    def anadir_acceso(bv, ctype, count, tipo, minimo=None, maximo=None):
        a = {"bufferView": bv, "componentType": ctype, "count": count, "type": tipo}
        if minimo is not None:
            a["min"] = minimo
            a["max"] = maximo
        accesos.append(a)
        return len(accesos) - 1

    p_arr = pos
    acc_pos = anadir_acceso(
        anadir_vista(struct.pack("<%df" % len(p_arr), *p_arr), 34962),
        5126, nverts, "VEC3",
        [min(p_arr[0::3]), min(p_arr[1::3]), min(p_arr[2::3])],
        [max(p_arr[0::3]), max(p_arr[1::3]), max(p_arr[2::3])])
    acc_nrm = anadir_acceso(
        anadir_vista(struct.pack("<%df" % len(nrm), *nrm), 34962),
        5126, nverts, "VEC3")
    acc_uv = anadir_acceso(
        anadir_vista(struct.pack("<%df" % len(uv), *uv), 34962),
        5126, nverts, "VEC2")
    acc_j = anadir_acceso(
        anadir_vista(bytes(joints), 34962),
        5121, nverts, "VEC4")
    acc_w = anadir_acceso(
        anadir_vista(struct.pack("<%df" % len(weights), *weights), 34962),
        5126, nverts, "VEC4")
    ibm_bytes = b"".join(struct.pack("<16f", *m) for m in ibm)
    acc_ibm = anadir_acceso(anadir_vista(ibm_bytes), 5126, len(ibm), "MAT4")
    bv_img = anadir_vista(png, None)

    # nodos: 0 metarig (raiz) | 1..68 huesos renombrados | malla (idx_malla)
    nodos = [None] * len(nodos_t)
    for i, n in enumerate(nodos_t):
        if i == 0:
            continue
        if i in nombre_canon:
            nn = {}
            for k in ("translation", "rotation", "scale", "children"):
                if k in n:
                    nn[k] = list(n[k]) if k == "children" else n[k]
            nn["name"] = nombre_canon[i]
            nodos[i] = nn
    # la malla pasa a ser su propio nodo (hermano de los huesos, como en V2)
    nodos[idx_malla] = {"name": "Shiba", "mesh": 0, "skin": 0}
    hijos_raiz = [idx_malla, i_spine]
    if i_neutral >= 0:
        hijos_raiz.append(i_neutral)
        # OJO (medido): NO reescribir el nodo de neutral_bone a pelo — el de
        # la plantilla trae una ROTACION (cuarto de vuelta en X) y x±0.61 de
        # la capa se apoyan en ella; perderla lo deforma. Ya esta renombrado
        # en el bucle de arriba (es uno de `nombre_canon`). :v
        if nodos[i_neutral] is None:
            nodos[i_neutral] = {"name": canonico("neutral_bone")}
    nodos[0] = {"name": "metarig", "children": hijos_raiz}
    # LIMPIAR: ningun hueso debe seguir apuntando a la malla como hijo
    for i, n in enumerate(nodos):
        if i != 0 and n is not None and "children" in n:
            n["children"] = [c for c in n["children"] if c != idx_malla]

    j = {
        "asset": {"version": "2.0", "generator": "tripofobia-bbmodel_a_glb"},
        "scene": 0,
        "scenes": [{"name": "Scene", "nodes": [0]}],
        "nodes": [n for n in nodos if n is not None],
        "meshes": [{
            "name": "Shiba",
            "primitives": [{
                "attributes": {
                    "POSITION": acc_pos, "NORMAL": acc_nrm,
                    "TEXCOORD_0": acc_uv,
                    "JOINTS_0": acc_j, "WEIGHTS_0": acc_w,
                },
                "material": 0,
                "mode": 4,
            }],
        }],
        "materials": [{
            "name": "shiba",
            "doubleSided": True,
            "pbrMetallicRoughness": {
                "baseColorTexture": {"index": 0},
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
        }],
        "textures": [{"source": 0, "sampler": 0}],
        "samplers": [{"magFilter": 9728, "minFilter": 9728,
                      "wrapS": 33071, "wrapT": 33071}],
        "images": [{"bufferView": bv_img, "mimeType": "image/png",
                    "name": "shiba.png"}],
        "skins": [{
            "joints": list(idx_huesos),
            "inverseBindMatrices": acc_ibm,
        }],
        "accessors": accesos,
        "bufferViews": bvistas,
        "buffers": [{"byteLength": 0}],
    }
    # nodes: los indices deben seguir siendo los de la plantilla (1..68)
    # -> se rellena sin huecos: al reutilizar los mismos indices no hay problema
    j["buffers"][0]["byteLength"] = len(bin_buf)
    escribir_glb(salida, j, bytes(bin_buf))
    print("escrito %s: %d bytes" % (salida, salida.stat().st_size))
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bbmodel", required=True)
    ap.add_argument("--esqueleto", required=True)
    ap.add_argument("--salida", required=True)
    ap.add_argument("--textura", default=None,
                    help="PNG a embeber (por defecto la del bbmodel)")
    ap.add_argument("--excluir", default=None,
                    help="Nombres de malla separados por comas (por defecto: %s)"
                         % ",".join(sorted(MALLAS_EXCLUIDAS)))
    args = ap.parse_args()
    excl = None if args.excluir is None else {x.strip() for x in args.excluir.split(",") if x.strip()}
    return convertir(Path(args.bbmodel), Path(args.esqueleto), Path(args.salida),
                     Path(args.textura) if args.textura else None, excl)


if __name__ == "__main__":
    sys.exit(main())
