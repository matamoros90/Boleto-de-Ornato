import re, sys
from playwright.sync_api import sync_playwright

BASE = "http://localhost:8080"
TOMAS = "/home/claude/ornato/pruebas/capturas"
import os; os.makedirs(TOMAS, exist_ok=True)
errores, consola = [], []

def main():
    with sync_playwright() as pw:
        nav = pw.chromium.launch()
        pag = nav.new_page(viewport={"width": 1280, "height": 900})
        pag.on("console", lambda m: consola.append(m.type + ": " + m.text) if m.type in ("error", "warning") else None)
        pag.on("pageerror", lambda e: errores.append(str(e)))

        def foto(nombre):
            pag.screenshot(path=f"{TOMAS}/{nombre}.png", full_page=True)

        # --- 1. Inicio
        pag.goto(BASE, wait_until="networkidle")
        assert "Emitir sin cuenta" not in pag.content(), "quedo el boton de invitado"
        foto("1-inicio")

        # --- 2. Registro
        pag.goto(BASE + "/registro.html", wait_until="networkidle")
        pag.fill("#correo", "marlon@demo.gt"); pag.fill("#password", "Clave2026")
        pag.fill("#password2", "Clave2026"); pag.fill("#nombres", "Marlon Darío")
        pag.fill("#apellidos", "Hernández Matamoros"); pag.fill("#nacimiento", "1995-05-20")
        pag.fill("#cui", "1234567891301")
        pag.wait_for_timeout(900)   # el CUI preselecciona depto y carga municipios
        depto = pag.input_value("#departamento"); muni = pag.input_value("#municipio")
        n_muni = pag.eval_on_selector("#municipio", "s => s.options.length")
        pag.fill("#telefono", "77641234")
        foto("2-registro")
        print(f"CUI preselecciono departamento={depto} municipio={muni}; opciones={n_muni}")
        assert depto == "13" and muni == "1", (depto, muni)
        assert n_muni == 34, n_muni       # 33 municipios + la opcion vacia
        pag.click("#btn-crear")
        pag.wait_for_selector("#exito", state="visible", timeout=8000)
        foto("3-registro-exito")

        # --- 3. Login
        pag.goto(BASE + "/login.html", wait_until="networkidle")
        pag.fill("#correo", "marlon@demo.gt"); pag.fill("#password", "Clave2026")
        pag.click("#btn-entrar")
        pag.wait_for_url("**/mis-boletos.html", timeout=8000)
        pag.wait_for_load_state("networkidle")
        assert "Todavía no" in pag.inner_text("#vacio") or pag.is_visible("#vacio")
        foto("4-mis-boletos-vacio")

        # --- 4. Formulario del boleto
        pag.goto(BASE + "/formulario-boleto.html", wait_until="networkidle")
        assert "1301" in pag.inner_text("#d-cui"), pag.inner_text("#d-cui")
        pag.fill("#ingreso", "7500")
        pag.wait_for_timeout(900)
        total = pag.inner_text("#c-total")
        print("calculo en pantalla:", pag.inner_text("#c-arbitrio"), "+", pag.inner_text("#c-multa"), "=", total)
        assert total == "Q150.00", total
        foto("5-calculo")
        pag.click("button[type=submit]")
        pag.wait_for_selector("#seccion-2", state="visible")
        assert pag.inner_text("#r-total") == "Q150.00"
        foto("6-resumen")
        pag.click("#btn-pagar")
        pag.wait_for_url("**/pasarela-simulada.html", timeout=8000)
        pag.wait_for_load_state("networkidle")
        assert pag.inner_text("#total") == "Q150.00", pag.inner_text("#total")
        foto("7-pasarela")

        # --- 5. Pago aprobado
        pag.fill("#numero", "4242424242424242"); pag.fill("#vence", "1230")
        pag.fill("#cvv", "123"); pag.fill("#titular", "MARLON HERNANDEZ")
        pag.click("#btn-pagar")
        pag.wait_for_url("**/espera-pago.html", timeout=8000)
        pag.wait_for_selector("#aprobado", state="visible", timeout=20000)
        codigo = pag.inner_text("#codigo")
        print("codigo emitido:", codigo)
        assert re.fullmatch(r"[0-9A-F]{12}", codigo), codigo
        foto("8-aprobado")

        # --- 6. Comprobante
        pag.click("#ver-comprobante")
        pag.wait_for_selector("#comprobante", state="visible", timeout=8000)
        rango = pag.inner_text("#c-rango")
        print("comprobante:", pag.inner_text("#c-codigo"), "|", rango, "|", pag.inner_text("#c-pago"))
        assert "NaN" not in pag.content(), "hay un NaN en el comprobante"
        assert rango == "Q6,000.01 a Q9,000.00", rango
        assert pag.inner_text("#c-letras").startswith("Son: CIENTO CINCUENTA")
        foto("9-comprobante")

        # --- 7. Verificacion publica
        pag.goto(BASE + f"/verificar.html?codigo={codigo}", wait_until="networkidle")
        pag.wait_for_selector("#resultado", state="visible", timeout=8000)
        print("verificacion:", pag.inner_text("#r-titulo"), "|", pag.inner_text("#r-muni"))
        assert pag.inner_text("#r-titulo") == "Boleto válido"
        assert pag.inner_text("#r-muni") == "Huehuetenango"
        foto("10-verificacion")

        # --- 8. Mis boletos y solicitud de anulacion
        pag.goto(BASE + "/mis-boletos.html", wait_until="networkidle")
        assert codigo in pag.content()
        foto("11-mis-boletos")
        pag.click("button:has-text('Solicitar anulación')")
        pag.fill("#motivo", "Declaré mal mi ingreso mensual")
        foto("12-solicitud")
        pag.click("#dlg-ok")
        pag.wait_for_selector("text=Solicitud enviada", timeout=8000)
        foto("13-solicitud-enviada")

        # --- 9. Panel del administrador
        pag.goto(BASE + "/login.html", wait_until="networkidle")
        pag.fill("#correo", "admin@ornato.demo"); pag.fill("#password", "(pon tu contraseña)")
        pag.click("#btn-entrar")
        pag.wait_for_url("**/admin.html", timeout=8000)
        pag.wait_for_load_state("networkidle")
        assert codigo in pag.content()
        foto("14-panel-boletos")
        pag.click("#tab-reporte"); pag.wait_for_timeout(1200)
        print("reporte:", pag.inner_text("#rep-emitidos"), "emitidos,", pag.inner_text("#rep-total"))
        assert "undefined" not in pag.inner_text("#filas-rep"), "meses undefined en el reporte"
        assert "Enero" in pag.inner_text("#filas-rep")
        foto("15-panel-reporte")
        pag.click("#tab-bitacora"); pag.wait_for_timeout(1200)
        assert "marlon@demo.gt" in pag.inner_text("#filas-bit")
        foto("16-panel-bitacora")
        pag.click("#tab-boletos")
        pag.click("button:has-text('Anular')")
        pag.wait_for_timeout(300)
        assert "Declaré mal mi ingreso" in pag.input_value("#motivo"), pag.input_value("#motivo")
        pag.click("#dlg-ok")
        pag.wait_for_timeout(1500)
        assert "anulado" in pag.inner_text("#mensaje-form").lower(), pag.inner_text("#mensaje-form")
        foto("17-anulado")

        # --- 10. Exento
        pag.goto(BASE + "/login.html", wait_until="networkidle")
        pag.fill("#correo", "marlon@demo.gt"); pag.fill("#password", "Clave2026")
        pag.click("#btn-entrar"); pag.wait_for_url("**/mis-boletos.html", timeout=8000)
        pag.goto(BASE + "/formulario-boleto.html", wait_until="networkidle")
        pag.fill("#ingreso", "250"); pag.wait_for_timeout(900)
        nota = pag.inner_text("#c-nota")
        print("exento:", nota)
        assert "Q300" in nota, nota
        pag.click("button[type=submit]"); pag.wait_for_selector("#seccion-2", state="visible")
        assert pag.is_hidden("#btn-pagar"), "se ofrecio pagar a un exento"
        foto("18-exento")

        nav.close()

    print("\nerrores de pagina:", errores or "ninguno")
    print("consola:", consola or "limpia")
    if errores:
        sys.exit(1)
    print("\nNAVEGADOR: todo el recorrido funciona")

main()
