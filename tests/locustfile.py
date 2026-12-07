import uuid
from locust import HttpUser, between, task


class AgroStockFieldUser(HttpUser):
    """
    Prueba de carga PERF-01 (RNF-02):
    Simula 20 operarios consultando catálogo y enviando lotes de sincronización.
    Ejecución:
      locust -f tests/locustfile.py --host https://function-bun-production-569d7430.up.railway.app --users 20 --spawn-rate 5 --run-time 1m --headless
    """

    wait_time = between(1, 3)
    token: str | None = None

    def on_start(self) -> None:
        resp = self.client.post(
            "/api/v1/auth/login",
            json={"rut": "14821903K", "pin": "123456"},
        )
        if resp.status_code == 200:
            self.token = resp.json().get("access_token")

    @task(3)
    def listar_insumos(self) -> None:
        if not self.token:
            return
        self.client.get(
            "/api/v1/insumos",
            headers={"Authorization": f"Bearer {self.token}"},
        )

    @task(1)
    def sync_batch_movimiento(self) -> None:
        if not self.token:
            return
        self.client.post(
            "/api/v1/sync/batch",
            headers={"Authorization": f"Bearer {self.token}"},
            json={
                "transacciones": [
                    {
                        "client_transaction_id": str(uuid.uuid4()),
                        "insumo_id": "1",
                        "tipo_movimiento": "EGRESO",
                        "cantidad": 0.1,
                        "observacion": "Prueba de carga PERF-01",
                    }
                ]
            },
        )
