# PDF to Word Backend

FastAPI backend for PDF to DOCX conversion.

## Deploy to Render.com

1. Push this folder to GitHub
2. Go to [render.com](https://render.com)
3. Create new "Web Service"
4. Connect your GitHub repo
5. Set Root Directory to `backend`
6. It will auto-detect Python and deploy

## Local Development

```bash
pip install -r requirements.txt
uvicorn main:app --reload --port 8001
```
