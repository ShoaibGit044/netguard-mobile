"""Settings and limits for the backend."""
from dataclasses import dataclass
from typing import Optional

PROTOCOL_VERSION = 1
DEFAULT_PROJECT_ID = "netguard-a991d"   # the NetGuard Firebase project (not a secret)
MIN_INTERVAL_SEC = 0.5
MAX_INTERVAL_SEC = 10.0


@dataclass
class Config:
    host: str = "0.0.0.0"
    port: int = 8765
    source: str = "auto"                 # auto | scapy | procnet | simulate
    iface: Optional[str] = None
    interval_sec: float = 1.0
    auth: str = "firebase-admin"         # firebase-admin | google-auth | none
    service_account: Optional[str] = None
    project_id: Optional[str] = None
    max_packets: int = 50                # recent packets kept per snapshot
    web_dir: Optional[str] = None        # a Flutter web build to serve at / (setup 3)
    show_qr: bool = True                 # print the pairing QR code in the terminal
    list_ifaces: bool = False            # --list-ifaces: print network cards and exit
    ids: bool = True                     # --ids on|off: intrusion detection
    ids_model: str = "auto"              # --ids-model auto|pyod|sklearn|zscore (anomaly layer)
    rules_dir: Optional[str] = None      # --rules-dir: extra .yar files (default backend/rules)
    ids_warmup: int = 60                 # --ids-warmup: intervals with traffic to learn from
    account: str = "ask"                 # --account ask|none: log in so the app can find this backend
    tunnel: bool = True                  # --no-tunnel: do not start the Cloudflare tunnel
