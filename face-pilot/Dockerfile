FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY model.py secure_template.py service.py download_models.py ./
ENV FACE_MODEL_DIR=/models
RUN python download_models.py
RUN useradd --uid 10001 --create-home facepilot && chown -R facepilot:facepilot /app /models
USER facepilot
CMD ["sh","-c","uvicorn service:app --host 0.0.0.0 --port ${PORT:-8080} --workers 1 --no-access-log --limit-concurrency 4"]
