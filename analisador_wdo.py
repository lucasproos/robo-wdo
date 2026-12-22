"""
Analisador gráfico WDO/WIN — mesma lógica do RoboAnaliseWDO.ntsl, em Python.

Uso:
    python analisador_wdo.py candles.csv
    python analisador_wdo.py candles.csv --min-conf 6 --tol-fibo 1.5 --saida sinais.csv

CSV aceito: o exportado pelo Profit (botão direito no gráfico > Exportar dados),
separador ';' ou ',', decimais com vírgula ou ponto. Colunas reconhecidas
(sem diferenciar maiúsculas/acentos):
    Data, Hora, Abertura, Máxima/Máximo, Mínima/Mínimo, Fechamento, Quantidade
    (opcional) Saldo de Agressão / Delta
Codificação do CSV: UTF-8 (com ou sem BOM), Windows-1252 ou latin-1 (detectada).
Requer Python 3.9 ou mais novo e pandas.
"""
import argparse
import os
import sys
import unicodedata

import pandas as pd


def _norm(s: str) -> str:
    s = unicodedata.normalize("NFKD", str(s)).encode("ascii", "ignore").decode()
    return s.strip().lower().replace(" ", "")


ALIASES = {
    "data": ["data", "date"],
    "hora": ["hora", "time"],
    "open": ["abertura", "open"],
    "high": ["maxima", "maximo", "high", "max"],
    "low": ["minima", "minimo", "low", "min"],
    "close": ["fechamento", "close", "fch", "ultimo"],
    "qty": ["quantidade", "qtd", "quantity", "volume"],
    "delta": ["saldodeagressao", "saldoagressao", "delta", "saldo"],
}


EXTENSOES_CSV = (".csv", ".txt")


def _pastas_permitidas() -> list:
    """Pastas de onde o script aceita ler e onde aceita gravar: a pasta atual,
    a pasta do próprio script e a pasta do usuário (Downloads, Documentos etc.)."""
    pastas = {os.getcwd(), os.path.dirname(os.path.abspath(__file__)), os.path.expanduser("~")}
    return [os.path.realpath(p) for p in pastas if p]


def _dentro_de_pasta_permitida(caminho_real: str) -> bool:
    for pasta in _pastas_permitidas():
        try:
            if os.path.commonpath([pasta, caminho_real]) == pasta:
                return True
        except ValueError:  # discos diferentes no Windows
            continue
    return False


def validar_caminho_csv(caminho: str, deve_existir: bool = True) -> str:
    """Resolve o caminho e recusa o que não for um arquivo .csv/.txt numa pasta permitida."""
    real = os.path.realpath(os.path.expanduser(caminho))
    if not real.lower().endswith(EXTENSOES_CSV):
        sys.exit(f"Arquivo recusado: use um arquivo .csv ou .txt ({caminho}).")
    if not _dentro_de_pasta_permitida(real):
        sys.exit(f"Arquivo recusado: ele precisa estar na pasta atual, na pasta do script "
                 f"ou dentro da sua pasta de usuário ({caminho}).")
    if deve_existir and not os.path.isfile(real):
        sys.exit(f"Arquivo não encontrado: {caminho}")
    return real


def detectar_codificacao(caminho: str) -> str:
    """UTF-8 (com ou sem BOM) se o arquivo for UTF-8 válido; senão cp1252; senão latin-1."""
    with open(caminho, "rb") as f:
        dados = f.read()
    for enc in ("utf-8-sig", "cp1252"):
        try:
            dados.decode(enc)
            return enc
        except UnicodeDecodeError:
            pass
    return "latin-1"


def carregar(caminho: str) -> pd.DataFrame:
    enc = detectar_codificacao(caminho)
    with open(caminho, encoding=enc) as f:
        primeira = f.readline()
    sep = ";" if primeira.count(";") >= primeira.count(",") else ","
    df = pd.read_csv(caminho, sep=sep, encoding=enc, dtype=str)

    # Para cada campo, pega a coluna do alias de maior prioridade (ordem da lista),
    # assim "Quantidade" ganha de "Volume" (que no Profit é volume financeiro).
    normalizadas = {_norm(c): c for c in df.columns}
    mapa = {}
    for chave, nomes in ALIASES.items():
        for nome in nomes:
            col = normalizadas.get(nome)
            if col is not None and col not in mapa:
                mapa[col] = chave
                break
    df = df.rename(columns=mapa)
    mapa_inv = {v: k for k, v in mapa.items()}
    faltando = {"data", "open", "high", "low", "close", "qty"} - set(df.columns)
    if faltando:
        sys.exit(f"Colunas não encontradas no CSV: {sorted(faltando)}")

    if "qty" in df.columns and _norm(mapa_inv.get("qty", "")) == "volume":
        print("Aviso: sem coluna 'Quantidade'; usando 'Volume' (financeiro) como peso da VWAP "
              "e do saldo aproximado.", file=sys.stderr)

    # Formato brasileiro (';' com vírgula decimal e ponto de milhar) só se os
    # preços tiverem vírgula; ';' com ponto decimal (Excel em inglês) fica como está.
    virgula_decimal = sep == ";" and df["close"].dropna().astype(str).str.contains(",").any()
    for c in ["open", "high", "low", "close", "qty", "delta"]:
        if c in df.columns:
            df[c] = pd.to_numeric(
                df[c].str.replace(".", "", regex=False).str.replace(",", ".", regex=False)
                if virgula_decimal else df[c],
                errors="coerce",
            )
    hora = df["hora"] if "hora" in df.columns else ""
    df["dt"] = pd.to_datetime(df["data"] + " " + hora, dayfirst=True, errors="coerce")
    df = df.dropna(subset=["dt", "open", "high", "low", "close"])
    return df.sort_values("dt").reset_index(drop=True)


def analisar(df: pd.DataFrame, curtas=(3, 14), periodos=(30, 50, 200), exponencial=True,
             min_conf=6, tol_fibo=1.5, gatilho=False) -> pd.DataFrame:
    d = df.copy()
    for nome, n in zip(("mmc1", "mmc2", "mm1", "mm2", "mm3"), (*curtas, *periodos)):
        d[nome] = (d["close"].ewm(span=n, adjust=False).mean() if exponencial
                   else d["close"].rolling(n, min_periods=1).mean())

    dia = d["dt"].dt.date
    tipico = (d["high"] + d["low"] + d["close"]) / 3
    d["vwap"] = (tipico * d["qty"]).groupby(dia).cumsum() / d["qty"].groupby(dia).cumsum()
    d["vwap"] = d["vwap"].fillna(d["close"])  # quantidade 0 no início do dia: igual ao .ntsl

    d["max_dia"] = d["high"].groupby(dia).cummax()
    d["min_dia"] = d["low"].groupby(dia).cummin()
    faixa = d["max_dia"] - d["min_dia"]
    for nome, k in [("f0", 0), ("f236", .236), ("f382", .382), ("f50", .5), ("f618", .618), ("f100", 1)]:
        d[nome] = d["min_dia"] + faixa * k

    if "delta" not in d.columns or d["delta"].isna().all():
        rng = d["high"] - d["low"]
        rng = rng.where(rng != 0)  # faixa zero -> NaN (float), sem avisos do pandas
        d["delta"] = (d["qty"] * (d["close"] - d["open"]) / rng).fillna(0.0).astype(float)

    perto = lambda preco, nivel: (preco - d[nivel]).abs() <= tol_fibo
    defesa = (d["close"] > d["open"]) & (
        perto(d["low"], "f236") | perto(d["low"], "f382") | perto(d["low"], "f50")
        | (d["low"] <= d["f0"] + tol_fibo))
    rejeicao = (d["close"] < d["open"]) & (
        perto(d["high"], "f618") | perto(d["high"], "f50") | perto(d["high"], "f382")
        | (d["high"] >= d["f100"] - tol_fibo))

    d["pts_compra"] = ((d["mmc1"] > d["mmc2"]).astype(int) + ((d["mm1"] > d["mm2"]) & (d["mm2"] > d["mm3"])).astype(int) + (d["close"] > d["mm1"])
                       + (d["close"] > d["mm3"])
                       + (d["close"] > d["vwap"]) + (d["delta"] > 0) + defesa)
    d["pts_venda"] = ((d["mmc1"] < d["mmc2"]).astype(int) + ((d["mm1"] < d["mm2"]) & (d["mm2"] < d["mm3"])).astype(int) + (d["close"] < d["mm1"])
                      + (d["close"] < d["mm3"])
                      + (d["close"] < d["vwap"]) + (d["delta"] < 0) + rejeicao)

    if gatilho:  # só no cruzamento da curta 1 com a curta 2
        acima, acima_ant = d["mmc1"] > d["mmc2"], d["mmc1"].shift(1) > d["mmc2"].shift(1)
        abaixo, abaixo_ant = d["mmc1"] < d["mmc2"], d["mmc1"].shift(1) < d["mmc2"].shift(1)
        compra = (d["pts_compra"] >= min_conf) & acima & ~acima_ant.fillna(True)
        venda = (d["pts_venda"] >= min_conf) & abaixo & ~abaixo_ant.fillna(True)
    else:
        compra = (d["pts_compra"] >= min_conf) & (d["pts_compra"].shift(1, fill_value=0) < min_conf)
        venda = (d["pts_venda"] >= min_conf) & (d["pts_venda"].shift(1, fill_value=0) < min_conf)
    d["sinal"] = ""
    d.loc[compra, "sinal"] = "COMPRA"
    d.loc[venda & ~compra, "sinal"] = "VENDA"
    return d


def resultado_simples(d: pd.DataFrame, candles_a_frente=5) -> pd.DataFrame:
    """Quanto o preço andou N candles depois de cada sinal (só para avaliação).

    A medição não atravessa o pregão: sinais a menos de N candles do fim do dia
    ficam sem valor (NaN).
    """
    futuro = d.groupby(d["dt"].dt.date)["close"].shift(-candles_a_frente)
    s = d[d["sinal"] != ""].copy()
    s["pontos_depois"] = (futuro[s.index] - s["close"]).where(s["sinal"] == "COMPRA",
                                                             s["close"] - futuro[s.index])
    return s


def main():
    ap = argparse.ArgumentParser(description="Análise gráfica WDO/WIN")
    ap.add_argument("csv")
    ap.add_argument("--curtas", type=int, nargs=2, default=[3, 14], metavar=("C1", "C2"))
    ap.add_argument("--gatilho", action="store_true", help="só sinaliza no cruzamento das médias curtas")
    ap.add_argument("--medias", type=int, nargs=3, default=[30, 50, 200], metavar=("M1", "M2", "M3"))
    ap.add_argument("--aritmetica", action="store_true", help="usa média aritmética em vez de exponencial")
    ap.add_argument("--min-conf", type=int, default=6)
    ap.add_argument("--tol-fibo", type=float, default=1.5)
    ap.add_argument("--candles-a-frente", type=int, default=5)
    ap.add_argument("--saida", default="sinais.csv")
    a = ap.parse_args()

    a.csv = validar_caminho_csv(a.csv)
    a.saida = validar_caminho_csv(a.saida, deve_existir=False)

    d = analisar(carregar(a.csv), a.curtas, a.medias, not a.aritmetica, a.min_conf, a.tol_fibo, a.gatilho)
    s = resultado_simples(d, a.candles_a_frente)

    ult = d.iloc[-1]
    vies = ("COMPRADOR" if ult.pts_compra >= 5 else "VENDEDOR" if ult.pts_venda >= 5 else "NEUTRO")
    print(f"\nÚltimo candle {ult['dt']:%d/%m %H:%M}  fech {ult.close:.2f}")
    m1, m2, m3 = a.medias
    c1, c2 = a.curtas
    print(f"  MM{c1} {ult.mmc1:.2f} | MM{c2} {ult.mmc2:.2f} | MM{m1} {ult.mm1:.2f} | MM{m2} {ult.mm2:.2f} | MM{m3} {ult.mm3:.2f} | VWAP {ult.vwap:.2f}")
    print(f"  Fibo do dia: 0% {ult.f0:.2f} | 23,6% {ult.f236:.2f} | 38,2% {ult.f382:.2f} | "
          f"50% {ult.f50:.2f} | 61,8% {ult.f618:.2f} | 100% {ult.f100:.2f}")
    print(f"  Placar: compra {ult.pts_compra}/7  venda {ult.pts_venda}/7  -> viés {vies}")

    print(f"\nSinais encontrados: {len(s)}")
    if len(s):
        cols = ["dt", "sinal", "close", "pts_compra", "pts_venda", "pontos_depois"]
        print(s[cols].tail(15).to_string(index=False))
        validos = s["pontos_depois"].dropna()
        if len(validos):
            print(f"\nApós {a.candles_a_frente} candles: acerto {(validos > 0).mean():.0%} | "
                  f"média {validos.mean():+.2f} pts | soma {validos.sum():+.2f} pts")
    s.to_csv(a.saida, sep=";", index=False, decimal=",")
    print(f"\nSinais salvos em {a.saida}")


if __name__ == "__main__":
    main()
