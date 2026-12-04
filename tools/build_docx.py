"""Genera el documento Word (y opcionalmente PDF) del documento de arquitectura.

Toma la carátula de una plantilla .docx, convierte docs/arquitectura.md en el cuerpo
y añade como anexos los ADR y la lista de verificación Well-Architected.

Uso:
  python tools/build_docx.py --plantilla caratula.docx --salida Catagna_Freddy_Tarea1.docx \
      --repo https://github.com/<usuario>/logiandes-catagna [--pdf]
"""
from __future__ import annotations

import argparse
import copy
import re
import subprocess
from pathlib import Path

from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor

RAIZ = Path(__file__).resolve().parents[1]
DOCS = RAIZ / "docs"
FUENTE = "Times New Roman"
AZUL = "1F3A5F"
BORDE = "B8C2CC"

CARATULA = {
    "tarea": "TAREA 1",
    "titulo": "Diseño de la arquitectura inicial de LogiAndes y evaluación con el marco Well-Architected",
    "curso": " Arquitectura de Soluciones en la Nube",
    "semana": "Semana 1 | Entregable 1 del proyecto integrador",
    "organizacion": " LogiAndes (caso del curso)",
    "fecha": " 28 de noviembre de 2026",
}


# ----------------------------------------------------------------------------
# Utilidades de formato
# ----------------------------------------------------------------------------
def fuente(run, tam=None, negrita=None, cursiva=None, color=None, nombre=FUENTE):
    run.font.name = nombre
    rpr = run._r.get_or_add_rPr()
    rfonts = rpr.find(qn("w:rFonts"))
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.insert(0, rfonts)
    for a in ("w:ascii", "w:hAnsi", "w:eastAsia", "w:cs"):
        rfonts.set(qn(a), nombre)
    if tam:
        run.font.size = Pt(tam)
    if negrita is not None:
        run.bold = negrita
    if cursiva is not None:
        run.italic = cursiva
    if color:
        run.font.color.rgb = RGBColor.from_string(color)


TOKEN = re.compile(r"(\*\*.+?\*\*|`[^`]+`|(?<![\w*])\*[^*\s][^*]*?\*(?![\w*]))")


def inline(par, texto, tam, negrita_base=False, color=None):
    for parte in TOKEN.split(texto):
        if not parte:
            continue
        if parte.startswith("**") and parte.endswith("**") and len(parte) > 4:
            inline_simple(par, parte[2:-2], tam, True, False, color)
        elif parte.startswith("`") and parte.endswith("`"):
            r = par.add_run(parte[1:-1])
            fuente(r, tam - 1, negrita_base, False, color, nombre="Consolas")
        elif parte.startswith("*") and parte.endswith("*") and len(parte) > 2:
            inline_simple(par, parte[1:-1], tam, negrita_base, True, color)
        else:
            inline_simple(par, parte, tam, negrita_base, False, color)


def inline_simple(par, texto, tam, negrita, cursiva, color):
    # permite cursiva dentro de negrita y viceversa de forma simple
    for i, trozo in enumerate(re.split(r"(?<![\w*])\*([^*]+)\*(?![\w*])", texto)):
        if trozo:
            r = par.add_run(trozo)
            fuente(r, tam, negrita, cursiva or (i % 2 == 1), color)


def formato_parrafo(p, alin=WD_ALIGN_PARAGRAPH.JUSTIFY, antes=0, despues=6, interlineado=1.15,
                    sangria=None, colgante=None, mantener=False):
    pf = p.paragraph_format
    p.alignment = alin
    pf.space_before = Pt(antes)
    pf.space_after = Pt(despues)
    pf.line_spacing = interlineado
    if sangria is not None:
        pf.left_indent = Cm(sangria)
    if colgante is not None:
        pf.first_line_indent = Cm(-colgante)
    if mantener:
        pf.keep_with_next = True


def sombrear(celda, color):
    tcpr = celda._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), color)
    tcpr.append(shd)


def bordes_tabla(tabla):
    tblpr = tabla._tbl.tblPr
    bordes = OxmlElement("w:tblBorders")
    for lado in ("top", "left", "bottom", "right", "insideH", "insideV"):
        b = OxmlElement(f"w:{lado}")
        b.set(qn("w:val"), "single")
        b.set(qn("w:sz"), "4")
        b.set(qn("w:space"), "0")
        b.set(qn("w:color"), BORDE)
        bordes.append(b)
    tblpr.append(bordes)
    mar = OxmlElement("w:tblCellMar")
    for lado, v in (("top", 35), ("left", 70), ("bottom", 35), ("right", 70)):
        m = OxmlElement(f"w:{lado}")
        m.set(qn("w:w"), str(v))
        m.set(qn("w:type"), "dxa")
        mar.append(m)
    tblpr.append(mar)
    layout = OxmlElement("w:tblLayout")
    layout.set(qn("w:type"), "fixed")
    tblpr.append(layout)


def fila_cabecera(fila):
    trpr = fila._tr.get_or_add_trPr()
    for etiqueta in ("w:cantSplit", "w:tblHeader"):
        e = OxmlElement(etiqueta)
        trpr.append(e)


def no_dividir(fila):
    trpr = fila._tr.get_or_add_trPr()
    trpr.append(OxmlElement("w:cantSplit"))


# ----------------------------------------------------------------------------
# Constructor del documento
# ----------------------------------------------------------------------------
class Constructor:
    def __init__(self, doc: Document, base: Path):
        self.doc = doc
        self.base = base
        self.anchos = None
        self.tam_tabla = 9
        self.en_referencias = False
        cuerpo = doc.element.body
        self.sectpr_final = cuerpo.find(qn("w:sectPr"))

    # -- secciones ---------------------------------------------------------
    def _salto_seccion(self, orientacion_que_termina: str):
        """Cierra la sección actual con la orientación indicada."""
        sp = copy.deepcopy(self.sectpr_final)
        pgsz = sp.find(qn("w:pgSz"))
        w, h = int(pgsz.get(qn("w:w"))), int(pgsz.get(qn("w:h")))
        if orientacion_que_termina == "landscape":
            pgsz.set(qn("w:w"), str(max(w, h)))
            pgsz.set(qn("w:h"), str(min(w, h)))
            pgsz.set(qn("w:orient"), "landscape")
        else:
            pgsz.set(qn("w:w"), str(min(w, h)))
            pgsz.set(qn("w:h"), str(max(w, h)))
            if qn("w:orient") in pgsz.attrib:
                del pgsz.attrib[qn("w:orient")]
        tipo = sp.find(qn("w:type"))
        if tipo is None:
            tipo = OxmlElement("w:type")
            sp.insert(0, tipo)
        tipo.set(qn("w:val"), "nextPage")
        self.saltos = getattr(self, "saltos", 0) + 1
        tp = sp.find(qn("w:titlePg"))  # solo la primera sección (la portada) va sin número
        if tp is not None and self.saltos > 1:
            sp.remove(tp)
        if self.saltos > 1:
            tpf = self.sectpr_final.find(qn("w:titlePg"))
            if tpf is not None:
                self.sectpr_final.remove(tpf)
        p = self.doc.add_paragraph()
        formato_parrafo(p, despues=0, interlineado=1.0)
        p.paragraph_format.space_after = Pt(0)
        p._p.get_or_add_pPr().append(sp)

    def salto_pagina(self):
        p = self.doc.add_paragraph()
        p.add_run().add_break(WD_BREAK.PAGE)
        formato_parrafo(p, despues=0)

    # -- bloques -----------------------------------------------------------
    def titulo(self, texto, nivel):
        estilo = {1: "Heading 1", 2: "Heading 2", 3: "Heading 3"}[nivel]
        p = self.doc.add_paragraph(style=estilo)
        inline(p, texto, {1: 14, 2: 12, 3: 11}[nivel])
        for r in p.runs:
            fuente(r, None, True, None, AZUL)
        p.paragraph_format.keep_with_next = True
        if nivel == 3:
            p.paragraph_format.space_before = Pt(8)
            p.paragraph_format.space_after = Pt(3)
        self.en_referencias = texto.strip().lower() == "referencias"

    def parrafo(self, texto):
        t = texto.strip()
        p = self.doc.add_paragraph()
        if t.startswith("**Tabla") or t.startswith("**Figura"):
            inline(p, t, 10)
            formato_parrafo(p, WD_ALIGN_PARAGRAPH.LEFT, antes=8, despues=3, mantener=True)
        elif t.startswith("*Fuente:*") or t.startswith("Fuente:"):
            inline(p, t, 9)
            formato_parrafo(p, WD_ALIGN_PARAGRAPH.LEFT, antes=2, despues=8)
        elif self.en_referencias:
            inline(p, t, 11)
            formato_parrafo(p, WD_ALIGN_PARAGRAPH.LEFT, despues=6, sangria=1.27, colgante=1.27)
        else:
            inline(p, t, 11)
            formato_parrafo(p)

    def vineta(self, texto, numero=None):
        p = self.doc.add_paragraph()
        marca = f"{numero}." if numero else "•"
        r = p.add_run(marca + "\t")
        fuente(r, 11)
        inline(p, texto, 11)
        formato_parrafo(p, despues=3, sangria=0.9, colgante=0.5)
        p.paragraph_format.tab_stops.add_tab_stop(Cm(0.9))

    def imagen(self, ruta: Path, ancho_cm: float):
        p = self.doc.add_paragraph()
        p.add_run().add_picture(str(ruta), width=Cm(ancho_cm))
        formato_parrafo(p, WD_ALIGN_PARAGRAPH.CENTER, despues=2, interlineado=1.0, mantener=True)

    def tabla(self, filas):
        celdas = [[c.strip() for c in f.strip().strip("|").split("|")] for f in filas]
        celdas = [f for f in celdas if not all(re.fullmatch(r":?-{2,}:?", c) for c in f)]
        ncol = len(celdas[0])
        t = self.doc.add_table(rows=len(celdas), cols=ncol)
        t.alignment = WD_TABLE_ALIGNMENT.CENTER
        bordes_tabla(t)
        anchos = self.anchos or [16.0 / ncol] * ncol
        for i, fila in enumerate(celdas):
            row = t.rows[i]
            if i == 0:
                fila_cabecera(row)
            else:
                no_dividir(row)
            for j in range(ncol):
                texto = fila[j] if j < len(fila) else ""
                c = row.cells[j]
                c.width = Cm(anchos[j])
                p = c.paragraphs[0]
                formato_parrafo(p, WD_ALIGN_PARAGRAPH.LEFT, despues=0, interlineado=1.0)
                if i == 0:
                    sombrear(c, AZUL)
                    inline(p, texto, self.tam_tabla, True, "FFFFFF")
                    p.paragraph_format.keep_with_next = True
                else:
                    if i % 2 == 0:
                        sombrear(c, "F2F5F9")
                    inline(p, texto, self.tam_tabla)
        if len(celdas) <= 12:  # tablas cortas: mantenerlas en una sola página
            for row in t.rows[:-1]:
                for c in row.cells:
                    for p in c.paragraphs:
                        p.paragraph_format.keep_with_next = True
        grid = t._tbl.tblGrid
        for j, gc in enumerate(grid.findall(qn("w:gridCol"))):
            gc.set(qn("w:w"), str(int(anchos[j] / 2.54 * 1440)))
        self.anchos = None
        self.tam_tabla = 9

    # -- markdown ----------------------------------------------------------
    def markdown(self, texto: str, desplazar_titulos=0):
        lineas = texto.splitlines()
        buf: list[str] = []
        i = 0

        def volcar():
            if buf:
                self.parrafo(" ".join(buf))
                buf.clear()

        while i < len(lineas):
            l = lineas[i].rstrip()
            s = l.strip()
            m_com = re.fullmatch(r"<!--\s*(.+?)\s*-->", s)
            if not s:
                volcar()
            elif m_com:
                volcar()
                orden = m_com.group(1)
                if orden.startswith("widths:"):
                    self.anchos = [float(x) for x in orden.split(":", 1)[1].split(",")]
                elif orden.startswith("tablefont:"):
                    self.tam_tabla = float(orden.split(":", 1)[1])
                elif orden == "landscape":
                    self._salto_seccion("portrait")
                elif orden == "portrait":
                    self._salto_seccion("landscape")
                elif orden == "pagebreak":
                    self.salto_pagina()
            elif s.startswith("#"):
                volcar()
                nivel = len(s) - len(s.lstrip("#"))
                texto_t = s[nivel:].strip()
                nivel = max(1, min(3, nivel - 1 + desplazar_titulos))
                self.titulo(texto_t, nivel)
            elif s.startswith("|"):
                volcar()
                filas = []
                while i < len(lineas) and lineas[i].strip().startswith("|"):
                    filas.append(lineas[i])
                    i += 1
                self.tabla(filas)
                continue
            elif s.startswith("!["):
                volcar()
                m = re.match(r"!\[[^\]]*\]\(([^)]+)\)(\{width=([\d.]+)\})?", s)
                self.imagen(self.base / m.group(1), float(m.group(3) or 16))
            elif s.startswith("```"):
                volcar()
                i += 1
                while i < len(lineas) and not lineas[i].strip().startswith("```"):
                    p = self.doc.add_paragraph()
                    fuente(p.add_run(lineas[i]), 8.5, nombre="Consolas")
                    formato_parrafo(p, WD_ALIGN_PARAGRAPH.LEFT, despues=0, interlineado=1.0)
                    i += 1
            elif re.match(r"^[-*] ", s):
                volcar()
                self.vineta(s[2:])
            elif re.match(r"^\d+\. ", s):
                volcar()
                n, resto = s.split(". ", 1)
                self.vineta(resto, int(n))
            elif s.startswith("(+)") or s.startswith("(−)") or s.startswith("Estado:"):
                volcar()
                self.parrafo(s)
            else:
                buf.append(s)
            i += 1
        volcar()


# ----------------------------------------------------------------------------
# Carátula
# ----------------------------------------------------------------------------
def preparar_caratula(doc: Document, repo: str):
    pars = doc.paragraphs
    idx_fin = next(i for i, p in enumerate(pars) if 'w:type="page"' in p._p.xml)
    cuerpo = doc.element.body
    ultimo = pars[idx_fin]._p
    # eliminar todo lo posterior a la carátula, salvo sectPr
    borrar, encontrado = [], False
    for el in list(cuerpo):
        if encontrado and el.tag != qn("w:sectPr"):
            borrar.append(el)
        if el is ultimo:
            encontrado = True
    for el in borrar:
        cuerpo.remove(el)

    def poner(p, *textos):
        runs = [r for r in p.runs if r.text]
        for r, t in zip(runs, textos):
            r.text = t
        for r in runs[len(textos):]:
            r.text = ""

    pars = doc.paragraphs
    poner(pars[0], CARATULA["tarea"])
    poner(pars[1], CARATULA["titulo"])
    poner(pars[2], "Curso:", CARATULA["curso"])
    poner(pars[3], CARATULA["semana"])
    poner(pars[5], "Organización analizada:", CARATULA["organizacion"])
    # Fecha: conservar el salto de página
    fecha = pars[idx_fin]
    runs = [r for r in fecha.runs if r.text]
    runs[0].text = "Fecha:"
    runs[1].text = CARATULA["fecha"]
    # Repositorio: si la plantilla ya trae la línea (carátula de una entrega anterior), se actualiza
    existente = next((p for p in pars[:idx_fin] if p.text.strip().startswith("Repositorio Git:")), None)
    if existente is not None:
        poner(existente, "Repositorio Git:", " " + repo)
        return
    # si no, nuevo párrafo antes de la fecha, copiando el formato
    nuevo = copy.deepcopy(pars[5]._p)
    fecha._p.addprevious(nuevo)
    from docx.text.paragraph import Paragraph

    pr = Paragraph(nuevo, fecha._parent)
    poner(pr, "Repositorio Git:", " " + repo)


CARATULA_T2 = {
    "tarea": "TAREA 2",
    "titulo": "Infraestructura base de LogiAndes como código: red segmentada, cómputo redundante y acceso endurecido",
    "curso": " Arquitectura de Soluciones en la Nube",
    "semana": "Semana 2 | Entregable 2 del proyecto integrador",
    "organizacion": " LogiAndes (caso del curso)",
    "fecha": " 30 de noviembre de 2026",
}


CARATULA_T3 = {
    "tarea": "TAREA 3",
    "titulo": "Capa de datos transaccional de LogiAndes: replicación, conmutación por error y respaldo continuo",
    "curso": " Arquitectura de Soluciones en la Nube",
    "semana": "Semana 2 | Entregable 3 del proyecto integrador",
    "organizacion": " LogiAndes (caso del curso)",
    "fecha": " 3 de diciembre de 2026",
}


CARATULA_T4 = {
    "tarea": "TAREA 4",
    "titulo": "Almacenamiento de objetos de LogiAndes: cifrado, gestión de claves y control de acceso de mínimo privilegio",
    "curso": " Arquitectura de Soluciones en la Nube",
    "semana": "Semana 2 | Entregable 4 del proyecto integrador",
    "organizacion": " LogiAndes (caso del curso)",
    "fecha": " 3 de diciembre de 2026",
}


def construir_informe(plantilla: Path, salida: Path, repo: str, md_ruta: Path, caratula: dict):
    """Informe autocontenido: carátula + Markdown (los anexos van dentro del propio Markdown)."""
    CARATULA.update(caratula)
    doc = Document(str(plantilla))
    preparar_caratula(doc, repo)
    c = Constructor(doc, md_ruta.parent)
    md = md_ruta.read_text(encoding="utf-8").split("<!-- docx:start -->", 1)[1]
    # <!-- adr:NNNN --> inserta el texto completo del ADR indicado (p. ej. como anexo)
    partes = re.split(r"<!--\s*adr:(\d{4})\s*-->", md)
    for i, parte in enumerate(partes):
        if i % 2 == 0:
            c.markdown(parte)
        else:
            adr = next((DOCS / "adr").glob(f"{parte}-*.md")).read_text(encoding="utf-8")
            adr = adr.split("\n", 1)[1]  # el título ya está en el encabezado del anexo
            adr = re.sub(r"^> ", "", adr, flags=re.M)
            c.markdown(adr, desplazar_titulos=1)
    doc.core_properties.title = CARATULA["titulo"]
    doc.core_properties.author = "Freddy Catagña"
    doc.save(str(salida))
    print(f"Word generado: {salida}")

def construir(plantilla: Path, salida: Path, repo: str):
    doc = Document(str(plantilla))
    preparar_caratula(doc, repo)
    c = Constructor(doc, DOCS)

    md = (DOCS / "arquitectura.md").read_text(encoding="utf-8")
    md = md.split("<!-- docx:start -->", 1)[1]
    c.markdown(md)

    # Anexo A: ADR completos
    c.salto_pagina()
    c.titulo("Anexo A. Registros de decisiones arquitectónicas (texto completo)", 1)
    for i, adr in enumerate(sorted((DOCS / "adr").glob("*.md"))):
        if i:
            c.salto_pagina()
        c.markdown(adr.read_text(encoding="utf-8"), desplazar_titulos=2)

    # Anexo B: lista de verificación Well-Architected
    c.salto_pagina()
    c.titulo("Anexo B. Lista de verificación de la revisión Well-Architected", 1)
    war = (DOCS / "revision-well-architected.md").read_text(encoding="utf-8")
    war = war.split("<!-- anexo:start -->", 1)[1].split("<!-- anexo:end -->", 1)[0]
    war = war.replace("### Lista de verificación y respuestas", "")
    c.markdown(war)

    doc.core_properties.title = CARATULA["titulo"]
    doc.core_properties.author = "Freddy Catagña"
    doc.save(str(salida))
    print(f"Word generado: {salida}")


def exportar_pdf(docx: Path) -> Path:
    pdf = docx.with_suffix(".pdf")
    ps = f"""
$w = New-Object -ComObject Word.Application
$w.Visible = $false
try {{
  $d = $w.Documents.Open('{docx}')
  $d.Fields.Update() | Out-Null
  $d.Save()
  $d.SaveAs2('{pdf}', 17)
  $paginas = $d.ComputeStatistics(2)
  $r = $d.Content
  $f = $r.Find
  $null = $f.Execute('Anexo A.')
  $anexo = $r.Information(3)
  $d.Close()
  Write-Output "Paginas totales: $paginas; el Anexo A empieza en la pagina $anexo"
}} finally {{ $w.Quit() }}
"""
    salida = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True)
    print(salida.stdout.strip() or salida.stderr.strip())
    return pdf


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plantilla", required=True, type=Path)
    ap.add_argument("--salida", required=True, type=Path)
    ap.add_argument("--repo", required=True)
    ap.add_argument("--pdf", action="store_true")
    ap.add_argument("--entregable", type=int, default=1, help="1: documento de arquitectura; 2: informe de la Tarea 2")
    a = ap.parse_args()
    if a.entregable == 4:
        construir_informe(a.plantilla, a.salida.resolve(), a.repo + " (etiqueta entregable-4)", DOCS / "informe-tarea4.md", CARATULA_T4)
    elif a.entregable == 3:
        construir_informe(a.plantilla, a.salida.resolve(), a.repo + " (etiqueta entregable-3)", DOCS / "informe-tarea3.md", CARATULA_T3)
    elif a.entregable == 2:
        construir_informe(a.plantilla, a.salida.resolve(), a.repo + " (etiqueta entregable-2)", DOCS / "informe-tarea2.md", CARATULA_T2)
    else:
        construir(a.plantilla, a.salida.resolve(), a.repo)
    if a.pdf:
        exportar_pdf(a.salida.resolve())
