set -u
API=http://localhost:8080/api
pasa=0; falla=0
chk() { # chk "nombre" esperado obtenido
  if [ "$2" = "$3" ]; then echo "  OK   $1"; pasa=$((pasa+1));
  else echo "  FALLA $1 -> esperaba [$2] obtuvo [$3]"; falla=$((falla+1)); fi
}
jq1() { python3 -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
rm -f /tmp/u1.txt /tmp/u2.txt /tmp/ad.txt
U1="-c /tmp/u1.txt -b /tmp/u1.txt -sS"; U2="-c /tmp/u2.txt -b /tmp/u2.txt -sS"; AD="-c /tmp/ad.txt -b /tmp/ad.txt -sS"
tok() { grep ornato_csrf $1 | awk '{print $7}'; }

echo "[1] Catalogos"
chk "340 municipios en 22 departamentos" 340 "$(for d in $(seq 1 22); do curl -sS $API/departamentos/$d/municipios | jq1 'len(d)'; done | paste -sd+ | bc)"
chk "Huehuetenango trae 33" 33 "$(curl -sS $API/departamentos/13/municipios | jq1 'len(d)')"
chk "Peten incluye El Chal" "El Chal" "$(curl -sS $API/departamentos/17/municipios | python3 "$(dirname "$0")/campo.py" -1 nombre)"

echo "[2] Registro"
chk "registro correcto" 201 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/auth/registro -H 'Content-Type: application/json' -d '{"correo":"marlon@demo.gt","password":"Clave2026","nombres":"Marlon","apellidos":"Matamoros","fechaNacimiento":"1995-05-20","cui":"1234567891301","nit":"","departamentoId":13,"municipioId":1,"telefono":"55551234"}')"
chk "correo repetido = CORREO_EXISTE" CORREO_EXISTE "$(curl -sS -X POST $API/auth/registro -H 'Content-Type: application/json' -d '{"correo":"marlon@demo.gt","password":"Clave2026","nombres":"X","apellidos":"Y","fechaNacimiento":"1995-05-20","cui":"2458193710115","nit":"","departamentoId":1,"municipioId":15,"telefono":""}' | jq1 'd["codigo"]')"
chk "CUI repetido = CUI_EXISTE" CUI_EXISTE "$(curl -sS -X POST $API/auth/registro -H 'Content-Type: application/json' -d '{"correo":"zzz@demo.gt","password":"Clave2026","nombres":"X","apellidos":"Y","fechaNacimiento":"1995-05-20","cui":"1234567891301","nit":"","departamentoId":13,"municipioId":1,"telefono":""}' | jq1 'd["codigo"]')"
chk "CUI invalido = 400" 400 "$(curl -sS -o /dev/null -w '%{http_code}' -X POST $API/auth/registro -H 'Content-Type: application/json' -d '{"correo":"q@demo.gt","password":"Clave2026","nombres":"X","apellidos":"Y","fechaNacimiento":"1995-05-20","cui":"1234567891399","nit":"","departamentoId":13,"municipioId":99,"telefono":""}')"

echo "[3] Sesion"
chk "clave incorrecta = 401" 401 "$(curl -sS -o /dev/null -w '%{http_code}' -X POST $API/auth/login -H 'Content-Type: application/json' -d '{"correo":"marlon@demo.gt","password":"mala"}')"
chk "login = USUARIO" USUARIO "$(curl $U1 -X POST $API/auth/login -H 'Content-Type: application/json' -d '{"correo":"marlon@demo.gt","password":"Clave2026"}' | jq1 'd["rol"]')"
T1=$(tok /tmp/u1.txt)
chk "perfil con DPI enmascarado" "**** ***** 1301" "$(curl $U1 $API/perfil | jq1 'd["cuiEnmascarado"]')"
chk "sin sesion no hay perfil" 401 "$(curl -sS -o /dev/null -w '%{http_code}' $API/perfil)"
chk "POST sin token CSRF = 403" 403 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/boletos/calculo -H 'Content-Type: application/json' -d '{"ingresoMensual":7500}')"

echo "[4] Calculo del arbitrio"
chk "Q7,500 fuera de plazo = Q150" 150.0 "$(curl $U1 -X POST $API/boletos/calculo -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":7500}' | jq1 'd["total"]')"
chk "Q250 exento" True "$(curl $U1 -X POST $API/boletos/calculo -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":250}' | jq1 'd["exento"]')"
chk "Q300.01 = Q4 de arbitrio" 4.0 "$(curl $U1 -X POST $API/boletos/calculo -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":300.01}' | jq1 'd["arbitrio"]')"
chk "mas de Q12,000 = Q150 de arbitrio" 150.0 "$(curl $U1 -X POST $API/boletos/calculo -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":50000}' | jq1 'd["arbitrio"]')"

echo "[5] Pago"
chk "exento no puede pagar" CONTRIBUYENTE_EXENTO "$(curl $U1 -X POST $API/pagos -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":250}' | jq1 'd["codigo"]')"
curl $U1 -o /dev/null -X POST $API/pagos -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":7500}'
chk "monto en espera" 150.0 "$(curl $U1 $API/pagos/ultimo | jq1 'd["total"]')"
chk "tarjeta no de prueba" INVALIDA "$(curl $U1 -X POST $API/pagos/prueba -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"numero":"5555555555554444"}' | jq1 'd["resultado"]')"
chk "tarjeta rechazada" RECHAZADO "$(curl $U1 -X POST $API/pagos/prueba -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"numero":"4000000000000002"}' | jq1 'd["resultado"]')"
chk "sin boleto tras el rechazo" None "$(curl $U1 $API/pagos/ultimo/estado | jq1 'd["codigo"]')"
curl $U1 -o /dev/null -X POST $API/pagos -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":7500}'
chk "tarjeta aprobada" APROBADO "$(curl $U1 -X POST $API/pagos/prueba -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"numero":"4242424242424242"}' | jq1 'd["resultado"]')"
COD=$(curl $U1 $API/boletos | jq1 'd[0]["codigo"]')
chk "codigo de 12 hexadecimales" 1 "$(printf '%s' "$COD" | grep -cE '^[0-9A-F]{12}$')"
chk "segundo boleto el mismo anio" BOLETO_YA_EMITIDO "$(curl $U1 -X POST $API/pagos -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":7500}' | jq1 'd["codigo"]')"

echo "[6] Comprobante y verificacion"
chk "rango de ingreso, no el sueldo" 6000.01 "$(curl $U1 $API/boletos/$COD | jq1 'd["rangoMin"]')"
chk "total en letras" "CIENTO CINCUENTA QUETZALES CON 00/100" "$(curl $U1 $API/boletos/$COD | jq1 'd["totalLetras"]')"
chk "marca de tarjeta separada" VISA "$(curl $U1 $API/boletos/$COD | jq1 'd["tarjetaMarca"]')"
chk "verificacion publica sin sesion" VIGENTE "$(curl -sS $API/verificacion/$COD | jq1 'd["estado"]')"
chk "verificacion enmascara el nombre" "M***** M********" "$(curl -sS $API/verificacion/$COD | jq1 'd["titular"]')"
chk "verificacion trae municipio" Huehuetenango "$(curl -sS $API/verificacion/$COD | jq1 'd["municipio"]')"
chk "codigo inexistente = 404" 404 "$(curl -sS -o /dev/null -w '%{http_code}' $API/verificacion/AAAAAAAAAAAA)"

echo "[7] Un usuario no ve datos de otro"
curl $U2 -o /dev/null -X POST $API/auth/registro -H 'Content-Type: application/json' -d '{"correo":"ana@demo.gt","password":"Clave2026","nombres":"Ana","apellidos":"Lopez","fechaNacimiento":"1990-02-02","cui":"2458193710115","nit":"","departamentoId":1,"municipioId":15,"telefono":""}'
curl $U2 -o /dev/null -X POST $API/auth/login -H 'Content-Type: application/json' -d '{"correo":"ana@demo.gt","password":"Clave2026"}'
T2=$(tok /tmp/u2.txt)
chk "comprobante ajeno = 404" 404 "$(curl $U2 -o /dev/null -w '%{http_code}' $API/boletos/$COD)"
chk "no aparece en sus boletos" 0 "$(curl $U2 $API/boletos | jq1 'len(d)')"
chk "no puede pedir su anulacion" 404 "$(curl $U2 -o /dev/null -w '%{http_code}' -X POST $API/boletos/$COD/solicitud-anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $T2" -d '{"motivo":"Boleto que no es mio"}')"
chk "usuario no entra al panel" 403 "$(curl $U2 -o /dev/null -w '%{http_code}' $API/admin/boletos)"

echo "[8] Anulacion"
chk "solicitud del dueno" 201 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/boletos/$COD/solicitud-anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"motivo":"Declare mal mi ingreso mensual"}')"
chk "solicitud repetida" SOLICITUD_EXISTENTE "$(curl $U1 -X POST $API/boletos/$COD/solicitud-anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"motivo":"Otra vez el mismo motivo"}' | jq1 'd["codigo"]')"
chk "motivo corto = 400" 400 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/boletos/$COD/solicitud-anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"motivo":"corto"}')"
chk "login admin" ADMIN "$(curl $AD -X POST $API/auth/login -H 'Content-Type: application/json' -d '{"correo":"admin@ornato.demo","password":"(pon tu contraseña)"}' | jq1 'd["rol"]')"
TA=$(tok /tmp/ad.txt)
chk "el panel ve la solicitud" "Declare mal mi ingreso mensual" "$(curl $AD "$API/admin/boletos?q=matamoros" | jq1 'd[0]["solicitud"]')"
chk "busqueda por ultimos 4 del DPI" 1 "$(curl $AD "$API/admin/boletos?q=1301" | jq1 'len(d)')"
chk "anulacion del admin" 200 "$(curl $AD -o /dev/null -w '%{http_code}' -X POST $API/admin/boletos/$COD/anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $TA" -d '{"motivo":"El contribuyente declaro mal su ingreso"}')"
chk "anular dos veces" YA_ANULADO "$(curl $AD -X POST $API/admin/boletos/$COD/anulacion -H "Content-Type: application/json" -H "X-CSRF-Token: $TA" -d '{"motivo":"Intento repetido de anulacion"}' | jq1 'd["codigo"]')"
chk "el usuario lo ve anulado" ANULADO "$(curl $U1 $API/boletos | jq1 'd[0]["estado"]')"
chk "puede pagar de nuevo ese anio" 201 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/pagos -H "Content-Type: application/json" -H "X-CSRF-Token: $T1" -d '{"ingresoMensual":7500}')"

echo "[9] Panel: reporte y bitacora"
chk "12 meses en el reporte" 12 "$(curl $AD "$API/admin/reportes/recaudacion?anio=2026" | jq1 'len(d["porMes"])')"
chk "los meses son numeros" 1 "$(curl $AD "$API/admin/reportes/recaudacion?anio=2026" | jq1 'd["porMes"][0]["mes"]')"
chk "cuenta el anulado" 1 "$(curl $AD "$API/admin/reportes/recaudacion?anio=2026" | jq1 'd["anulados"]')"
chk "bitacora atribuye la emision al usuario" "marlon@demo.gt" "$(curl $AD $API/admin/bitacora | python3 -c "import json,sys;d=json.load(sys.stdin);print([x['usuario'] for x in d if x['accion']=='INSERT BOLETO'][-1])")"
chk "bitacora atribuye el registro al usuario" "marlon@demo.gt" "$(curl $AD $API/admin/bitacora | python3 -c "import json,sys;d=json.load(sys.stdin);print([x['usuario'] for x in d if x['accion']=='INSERT CONTRIBUYENTE'][-1])")"
chk "bitacora registra al admin" 1 "$(curl $AD $API/admin/bitacora | python3 -c "import json,sys;d=json.load(sys.stdin);print(len([x for x in d if x['usuario']=='admin@ornato.demo']) > 0 and 1 or 0)")"
chk "cerrar sesion" 200 "$(curl $U1 -o /dev/null -w '%{http_code}' -X POST $API/auth/logout -H "X-CSRF-Token: $T1")"
chk "ya no hay perfil" 401 "$(curl $U1 -o /dev/null -w '%{http_code}' $API/perfil)"

echo
echo "RESULTADO: $pasa pruebas bien, $falla mal"
[ "$falla" -eq 0 ]
