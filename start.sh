#!/bin/sh
# TaskEarn Backend Startup Script
# This script properly sets up the environment and starts the Flask API

cd /app/backend 2>/dev/null || cd /app || cd ./backend

# Export PORT if not already set
export PORT=${PORT:-5000}

# Start gunicorn (gthread single-worker keeps Socket.IO rooms/sessions unified + supports WebSockets via simple-websocket)
exec gunicorn -w 1 -k gthread --threads 64 -b 0.0.0.0:$PORT --timeout 120 --access-logfile - --error-logfile - server:wsgi_app
