from fastapi import FastAPI, UploadFile, File, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
import tempfile
import os
import shutil
import subprocess
import uuid
import asyncio
import concurrent.futures
import logging
from typing import List, Optional
from pathlib import Path
from pdf2docx import Converter
from PyPDF2 import PdfReader
from docx import Document
import pdfplumber
import difflib
import uvicorn

# Reusable process pool across requests
MAX_WORKERS = int(os.environ.get("MAX_WORKERS", str(max(1, (os.cpu_count() or 1)))))
_PROCESS_POOL: Optional[concurrent.futures.ProcessPoolExecutor] = None


def get_process_pool() -> concurrent.futures.ProcessPoolExecutor:
    global _PROCESS_POOL
    if _PROCESS_POOL is None:
        _PROCESS_POOL = concurrent.futures.ProcessPoolExecutor(max_workers=MAX_WORKERS)
    return _PROCESS_POOL


# Logging setup
LOG_ROOT = Path(os.path.join(os.path.dirname(__file__), os.pardir, "logs")).resolve()
LOG_ROOT.mkdir(parents=True, exist_ok=True)
LOG_FILE = LOG_ROOT / "conversion.log"
LOGGER = logging.getLogger("pdf2word")
LOGGER.setLevel(logging.INFO)
if not LOGGER.handlers:
    formatter = logging.Formatter("%(asctime)s %(levelname)s %(message)s")
    fh = logging.FileHandler(LOG_FILE, encoding="utf-8")
    fh.setLevel(logging.INFO)
    fh.setFormatter(formatter)
    sh = logging.StreamHandler()
    sh.setLevel(logging.INFO)
    sh.setFormatter(formatter)
    LOGGER.addHandler(fh)
    LOGGER.addHandler(sh)


app = FastAPI(title="PDF to DOCX Converter")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

static_dir = os.path.join(os.path.dirname(__file__), "static")
if not os.path.isdir(static_dir):
    raise RuntimeError(f"Static directory not found: {static_dir}")
app.mount("/static", StaticFiles(directory=static_dir), name="static")


@app.get("/")
async def serve_index():
    return FileResponse(os.path.join(static_dir, "index.html"))


@app.get("/download/{session_id}/{filename}")
async def download_file(session_id: str, filename: str):
    tmp_root = os.path.join(tempfile.gettempdir(), "pdf2word_downloads")
    file_path = os.path.join(tmp_root, session_id, filename)
    if not os.path.exists(file_path):
        raise HTTPException(status_code=404, detail="File not found")
    return FileResponse(
        file_path,
        media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'}
    )


def similar_text(a: str, b: str) -> bool:
    if not a or not b:
        return False
    ratio = difflib.SequenceMatcher(None, a.strip(), b.strip()).ratio()
    return ratio > 0.98


def process_pdf(pdf_path: str) -> Optional[str]:
    LOGGER.info("Begin conversion for %s", pdf_path)
    try:
        sample_text = ""
        try:
            reader = PdfReader(pdf_path)
            sample_text = (reader.pages[0].extract_text() or "").strip() if reader.pages else ""
        except Exception:
            sample_text = ""

        pdf_to_convert = pdf_path
        if len(sample_text) < 50:
            ocr_pdf = os.path.splitext(pdf_path)[0] + "_ocr.pdf"
            try:
                ocr_lang = os.environ.get("OCR_LANG", "eng")
                psm = os.environ.get("TESSERACT_PSM", "3")
                ocr_args = [
                    "ocrmypdf",
                    "--skip-text",
                    "--deskew",
                    "--rotate-pages",
                    "--clean",
                    "--remove-background",
                    "--optimize",
                    "3",
                    "--tesseract-lang",
                    ocr_lang,
                    "--tesseract-pagesegmode",
                    psm,
                    pdf_path,
                    ocr_pdf,
                ]
                subprocess.run(ocr_args, check=True)
                if os.path.exists(ocr_pdf):
                    pdf_to_convert = ocr_pdf
            except FileNotFoundError:
                LOGGER.warning("ocrmypdf not installed; skipping OCR for %s", pdf_path)
            except subprocess.CalledProcessError as e:
                LOGGER.exception("ocrmypdf failed for %s: %s", pdf_path, e)

        out_docx = os.path.splitext(pdf_to_convert)[0] + ".docx"
        try:
            LOGGER.info("Starting pdf2docx conversion for %s", pdf_to_convert)
            converter = Converter(pdf_to_convert)
            converter.convert(out_docx, start=0, end=None)
            converter.close()
        except Exception as e:
            LOGGER.exception("pdf2docx conversion failed for %s: %s", pdf_to_convert, e)
            return None

        doc_text = ""
        try:
            doc = Document(out_docx)
            doc_text = "\n".join(p.text for p in doc.paragraphs).strip()
        except Exception:
            doc_text = ""

        if len(doc_text) < 400:
            ocr_text_pages = []
            try:
                with pdfplumber.open(pdf_to_convert) as pdf:
                    for page in pdf.pages:
                        text = page.extract_text() or ""
                        ocr_text_pages.append(text.strip())
            except Exception:
                try:
                    reader = PdfReader(pdf_to_convert)
                    for page in reader.pages:
                        text = page.extract_text() or ""
                        ocr_text_pages.append(text.strip())
                except Exception:
                    ocr_text_pages = []

            if ocr_text_pages:
                rebuilt = Document()
                prev_lines: List[str] = []
                for page_text in ocr_text_pages:
                    if not page_text:
                        rebuilt.add_page_break()
                        prev_lines = []
                        continue
                    for raw_line in page_text.splitlines():
                        line = raw_line.strip()
                        if not line:
                            continue
                        last_line = prev_lines[-1] if prev_lines else ""
                        if line == last_line or similar_text(line, last_line):
                            continue
                        rebuilt.add_paragraph(line)
                        prev_lines.append(line)
                        if len(prev_lines) > 8:
                            prev_lines.pop(0)
                    rebuilt.add_page_break()
                rebuilt.save(out_docx)

        LOGGER.info("Finished conversion for %s", pdf_path)
        return out_docx
    except Exception as e:
        LOGGER.exception("Unexpected error converting %s: %s", pdf_path, e)
        return None


@app.post("/convert")
async def convert(files: List[UploadFile] = File(...)):
    if not files:
        raise HTTPException(status_code=400, detail="No files uploaded")

    tmpdir = tempfile.mkdtemp()
    LOGGER.info("Received %d files for processing", len(files))
    try:
        uploaded_paths = []
        for upload in files:
            filename = os.path.basename(upload.filename)
            pdf_path = os.path.join(tmpdir, filename)
            with open(pdf_path, "wb") as f:
                f.write(await upload.read())
            uploaded_paths.append(pdf_path)

        loop = asyncio.get_running_loop()
        pool = get_process_pool()
        tasks = [loop.run_in_executor(pool, process_pdf, path) for path in uploaded_paths]
        results = await asyncio.gather(*tasks)
        docx_paths = [res for res in results if res]

        if not docx_paths:
            raise HTTPException(status_code=500, detail="Conversion failed for all files")

        session_id = str(uuid.uuid4())
        tmp_root = os.path.join(tempfile.gettempdir(), "pdf2word_downloads")
        os.makedirs(tmp_root, exist_ok=True)
        session_dir = os.path.join(tmp_root, session_id)
        os.makedirs(session_dir, exist_ok=True)

        download_urls = []
        for docx in docx_paths:
            dest = os.path.join(session_dir, os.path.basename(docx))
            shutil.copyfile(docx, dest)
            download_urls.append(f"/download/{session_id}/{os.path.basename(docx)}")

        async def cleanup_later(path: str, delay: int = 600):
            await asyncio.sleep(delay)
            try:
                shutil.rmtree(path)
            except Exception:
                pass

        asyncio.create_task(cleanup_later(session_dir, 600))
        return JSONResponse({"files": download_urls})
    finally:
        try:
            shutil.rmtree(tmpdir)
        except Exception:
            pass


if __name__ == "__main__":
    uvicorn.run("backend.main:app", host="0.0.0.0", port=8000, reload=True)
