import sys
import os
import time
# ensure project root on path
root = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
if root not in sys.path:
    sys.path.insert(0, root)

from backend.main import process_pdf

if __name__ == '__main__':
    if len(sys.argv) < 2:
        print('Usage: python process_file.py <pdf_path>')
        sys.exit(2)
    pdf = sys.argv[1]
    pdf = os.path.abspath(pdf)
    if not os.path.exists(pdf):
        print('PDF not found:', pdf)
        sys.exit(1)
    start = time.time()
    out = process_pdf(pdf)
    elapsed = time.time() - start
    print('OUT_PATH:', out)
    print('ELAPSED_SECONDS:', elapsed)
