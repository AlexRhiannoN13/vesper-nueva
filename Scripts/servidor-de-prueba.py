"""Un servidor que habla como llama.cpp u Ollama, para el recorrido: guarda lo que recibe y contesta siempre lo mismo."""
import http.server, json, sys, time

class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        with open(sys.argv[2], "a", encoding="utf8") as f:
            f.write(self.path + " " + json.dumps(json.loads(body), ensure_ascii=False) + "\n")
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
        for word in ["Contesta ", "el otro ", "modelo: ", "recibí tu pregunta."]:
            self.wfile.write(("data: " + json.dumps({"choices": [{"delta": {"content": word}}]}) + "\n\n").encode()); self.wfile.flush(); time.sleep(0.3)
        self.wfile.write(b"data: [DONE]\n\n")
    def log_message(self, *a): pass

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
