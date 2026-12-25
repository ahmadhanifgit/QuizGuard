"""Read text only from bounded OOXML packages, without unpacking to disk."""
from io import BytesIO
from zipfile import ZipFile

from defusedxml.ElementTree import iterparse
from docx import Document
from docx.oxml.ns import qn
from docx.text.paragraph import Paragraph
from pptx import Presentation
from pptx.enum.shapes import MSO_SHAPE_TYPE

MIME = {
    "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
}
MAX_EXPANDED = 50 * 1024 * 1024
MAX_PARTS = 3000
MAX_PARAGRAPHS = 5000


def check_package(data, kind):
    main = "ppt/presentation.xml" if kind == "pptx" else "word/document.xml"
    with ZipFile(BytesIO(data)) as package:
        names = package.namelist()
        if len(names) > MAX_PARTS or sum(i.file_size for i in package.infolist()) > MAX_EXPANDED:
            raise OverflowError
        if main not in names or len(set(names)) != len(names):
            raise ValueError
        for name in names:
            if name.lower().endswith("vbaproject.bin"):
                raise ValueError
            if name.lower().endswith((".xml", ".rels")):
                with package.open(name) as stream:
                    for _, element in iterparse(stream, forbid_dtd=True):
                        element.clear()


def slide_text(shapes):
    for shape in shapes:
        if shape.shape_type == MSO_SHAPE_TYPE.GROUP:
            yield from slide_text(shape.shapes)
        elif shape.has_text_frame:
            yield shape.text
        elif shape.has_table:
            for cell in shape.table.iter_cells():
                if not cell.is_spanned:
                    yield cell.text


def units(data, kind):
    if kind == "pptx":
        for slide in Presentation(BytesIO(data)).slides:
            yield "\n".join(slide_text(slide.shapes))
    else:
        doc = Document(BytesIO(data))
        # Include paragraphs in table cells in document order.
        for node in doc.element.body.iter(qn("w:p")):
            yield Paragraph(node, doc).text


def extract(data, kind, max_pages, max_chars):
    limit = max_pages if kind == "pptx" else MAX_PARAGRAPHS
    result = []
    total = 0
    try:
        check_package(data, kind)
        for number, text in enumerate(units(data, kind), 1):
            text = text.strip()
            total += len(text)
            if number > limit or total > max_chars:
                return [], "lecture_too_long"
            if text:
                result.append((number, text))
    except OverflowError:
        return [], "lecture_too_long"
    except Exception:
        return [], f"broken_{kind}"
    return result, None if result else f"empty_{kind}"
