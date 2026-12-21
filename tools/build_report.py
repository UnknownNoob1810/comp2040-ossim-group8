#!/usr/bin/env python3
"""
build_report.py: render REPORT.md -> results/report.html -> REPORT.pdf.

Uses pandoc (native or via WSL on Windows) to convert Markdown into an HTML5
fragment, wraps it with tools/report.css, and prints to PDF via Chrome/Edge
headless.
"""
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MD_PATH = os.path.join(ROOT, "REPORT.md")
CSS_PATH = os.path.join(ROOT, "tools", "report.css")
OUT_DIR = os.path.join(ROOT, "results")
HTML_PATH = os.path.join(OUT_DIR, "report.html")
PDF_PATH = os.path.join(ROOT, "REPORT.pdf")


def run_pandoc(md_bytes):
    args = ["pandoc", "-f", "gfm+implicit_figures+raw_html", "-t", "html5"]
    if shutil.which("pandoc"):
        cmd = args
    elif shutil.which("wsl"):
        cmd = ["wsl", "-d", "Ubuntu", "--"] + args
    else:
        raise RuntimeError("pandoc not found (install pandoc or use WSL Ubuntu)")
    proc = subprocess.run(cmd, input=md_bytes, capture_output=True, check=True)
    return proc.stdout.decode("utf-8")


def find_browser():
    candidates = [
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    for name in ("google-chrome", "chromium", "chromium-browser", "microsoft-edge"):
        p = shutil.which(name)
        if p:
            return p
    raise RuntimeError("Chrome or Edge not found for headless PDF export")


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(MD_PATH, "rb") as f:
        md_bytes = f.read().replace(b"\r\n", b"\n")
    with open(CSS_PATH, "r", encoding="utf-8") as f:
        css = f.read()

    body = run_pandoc(md_bytes)
    # results/report.html sits inside results/, so rewrite plot paths relative to it.
    body = body.replace('src="results/plots/', 'src="plots/')

    html = (
        "<!DOCTYPE html>\n"
        "<html lang=\"en\">\n"
        "<head>\n"
        "  <meta charset=\"utf-8\">\n"
        "  <title>COMP2040 Final Report - Group 8</title>\n"
        "  <style>\n" + css + "\n  </style>\n"
        "</head>\n"
        "<body>\n" + body + "\n</body>\n"
        "</html>\n"
    )
    with open(HTML_PATH, "w", encoding="utf-8") as f:
        f.write(html)

    browser = find_browser()
    file_url = "file:///" + HTML_PATH.replace("\\", "/").lstrip("/")
    cmd = [
        browser,
        "--headless=new",
        "--disable-gpu",
        "--no-pdf-header-footer",
        f"--print-to-pdf={PDF_PATH}",
        file_url,
    ]
    subprocess.run(cmd, check=True)
    print(f"wrote {PDF_PATH}")

    try:
        import pypdf
        reader = pypdf.PdfReader(PDF_PATH)
        print(f"pages: {len(reader.pages)}")
        for i, page in enumerate(reader.pages, 1):
            txt = " ".join((page.extract_text() or "").split())
            print(f"  P{i:2d}: {len(txt):4d} chars | {txt[:75]} ... {txt[-45:]}")
    except ImportError:
        pass


if __name__ == "__main__":
    main()
