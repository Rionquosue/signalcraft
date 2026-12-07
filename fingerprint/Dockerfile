FROM python:3.12-slim
RUN pip install --no-cache-dir Pillow==11.3.0 opencv-python-headless==4.12.0.88 numpy==2.2.6
WORKDIR /app
COPY server.py orb.py ./
USER 10001:10001
ENTRYPOINT ["python", "server.py"]
