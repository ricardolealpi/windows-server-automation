# Automated Corporate Onboarding System

A production-ready PowerShell solution that automates user provisioning in Active Directory environments. Users are matched by their **EmployeeID** (an HR-issued identifier stored in AD), not by their name, so the script can run any number of times without duplicating or skipping accounts. It dynamically creates Organizational Units, generates cryptographically secure passwords and keeps a centralized audit log.

> **v3.0.0 is a breaking change:** the CSV now requires an `EmployeeID` column. See [Migrating from v2.x](#migrating-from-v2x).

---

## Screenshots

<!-- TODO: refresh these four captures with a v3.0.0 run -->

### Execution — New Users
![New user provisioning](docs/screenshots/01-execution-new-users.png)

### Idempotency — Re-run with no changes
![Idempotency skip](docs/screenshots/02-idempotency-skip.png)

### Audit Log
![Audit log output](docs/screenshots/03-audit-log.png)

### Active Directory Structure after provisioning
![AD structure](docs/screenshots/04-ad-structure.png)

---

## Why EmployeeID?

Names are labels; they are not identities. Matching on name + OU (v2.x) breaks in real organizations:

| Situation | Name-based (v2.x) | EmployeeID-based (v3.0) |
|---|---|---|
| Two employees called *Elena Gomez* in the same department | The second one is silently skipped as "already exists" | Both are provisioned (`elena.gomez`, `elena.gomez1`) |
| An employee changes surname | A duplicate account is created | Matched by ID; a warning reports the name difference |
| Typo or rename in the `Department` column | A new OU and a duplicate user | Matched by ID; a warning reports the department mismatch |
| Re-running the same CSV | Safe only if names never collide | Strictly idempotent |

`sAMAccountName` is still required by AD, but it is now just *a free logon name*. Identity lives in `employeeID`.

> AD does **not** enforce uniqueness of `employeeID`. The script does: duplicate IDs inside the CSV are rejected before any change, and an ID already assigned to several AD accounts is reported instead of guessed.

---

## Key Features

- **Identity by EmployeeID** — Domain-wide lookup on the `employeeID` attribute decides whether a user already exists. Already-provisioned users are skipped; no duplicates, no silent omissions.
- **Pre-flight CSV Validation** — Required columns, EmployeeID format (1–16 chars: letters, digits, `-`, `_`) and duplicate IDs are checked before touching AD. Invalid rows are logged and skipped without aborting the batch.
- **Legacy Account Adoption** — `-AdoptLegacyAccounts` stamps the EmployeeID on accounts created by v2.x so an upgrade never creates duplicates.
- **Safe Username Generation** — Accents and spaces are normalized to ASCII (`María José Pérez` → `mariajose.perez`), usernames are capped at 20 characters and checked for uniqueness across *all* AD objects. Homonyms get a numeric suffix.
- **Dynamic OU Creation** — Creates the base OU and any missing Department OU on the fly.
- **Cryptographically Secure Passwords** — 16 characters from `RandomNumberGenerator` with unbiased sampling and at least one lowercase, uppercase, digit and symbol, so the AD complexity policy is always met. *"User must change password at next logon"* is enforced.
- **Dry Run** — `-WhatIf` shows what would happen without touching AD.
- **Centralized Audit Logging** — Every state change, skip, warning and error goes to `onboarding.log` with timestamps and severity, plus a final summary. Temporary passwords are **not** written to this log.
- **Graceful Error Handling** — Each row is processed in its own `try/catch`. A failed lookup is never treated as "user does not exist", so an AD outage cannot cause duplicates. The script exits with code `1` if any row failed.
- **Auto Domain Detection** — Domain DN and UPN suffix come from `Get-ADDomain`; no hardcoded values.

---

## System Requirements

| Requirement | Detail |
|---|---|
| Operating System | Windows Server 2025 / 2022 / 2019 / 2016 / 2012 R2 |
| PowerShell | 5.1 or later (PS 7 compatible) |
| Module | `ActiveDirectory` (native on DCs, or via RSAT on workstations) |
| Permissions | Account running the script must have rights to create OUs and Users in AD |

> Tested on Windows Server 2022 Core and Windows 10 with RSAT.

---

## Repository Structure

```
active-directory-onboarding/
├── create-users.ps1
├── employees-template.csv
├── .gitignore                 # excludes onboarding.log and credentials.csv
├── README.md
└── docs/
    └── screenshots/
        ├── 01-execution-new-users.png
        ├── 02-idempotency-skip.png
        ├── 03-audit-log.png
        └── 04-ad-structure.png
```

---

## CSV Format

| Column | Required | Notes |
|---|---|---|
| `EmployeeID` | Yes | Unique, stable HR identifier. 1–16 chars: letters, digits, `-`, `_`. Keep leading zeros (save the CSV as text/UTF-8; Excel may strip them). |
| `FirstName` | Yes | Accents allowed. |
| `LastName` | Yes | Accents allowed. |
| `Department` | Yes | Becomes `OU=<Department>,OU=Usuarios,<domain>`. |
| `Title` | No | Empty values are handled safely. |
| `Office` | No | Empty values are handled safely. |

```csv
EmployeeID,FirstName,LastName,Department,Title,Office
1001,John,Doe,IT,Systems Administrator,Madrid-HQ
1002,Jane,Smith,HR,HR Manager,Murcia
1003,Carlos,Martínez,Finance,Financial Analyst,Barcelona
```

The file must be saved as **UTF-8**.

---

## How to Use

**1. Clone the repository**
```bash
git clone https://github.com/ricardolealpi/windows-server-automation.git
cd windows-server-automation/active-directory-onboarding
```

**2. Populate the CSV** following the format above.

**3. Preview the changes (recommended)**
```powershell
Set-ExecutionPolicy RemoteSigned -Scope Process
.\create-users.ps1 -WhatIf
```

**4. Run the script as Administrator on a Domain Controller or RSAT machine**
```powershell
.\create-users.ps1
```

**5. Review the audit log and hand over the credentials**
```powershell
Get-Content .\onboarding.log
Import-Csv .\credentials.csv   # temporary passwords of the users created in this run
```

### Parameters

| Parameter | Default | Description |
|---|---|---|
| `-CsvPath` | `employees-template.csv` next to the script | Employees file. |
| `-BaseOUName` | `Usuarios` | Root OU holding one child OU per department. |
| `-CredentialPath` | `credentials.csv` next to the script | Where temporary passwords are written. |
| `-AdoptLegacyAccounts` | off | Stamp EmployeeID on v2.x accounts (see below). |
| `-WhatIf` / `-Confirm` | — | Standard PowerShell dry run / confirmation. |

### Sample run

With the included `employees-template.csv` on an empty domain, the first run produces:

| Row | Result |
|---|---|
| 1001 John Doe (IT) | created as `john.doe` |
| 1002 Jane Smith (HR) | created as `jane.smith` |
| 1003 (no first name) | skipped, error |
| 1004 (no department) | skipped, error |
| 1005 John Doe (Marketing) | created as `john.doe1` |
| 1006 / 1007 Elena Gomez (HR) | created as `elena.gomez` / `elena.gomez1` |
| 0008 María José Pérez (Finance) | created as `mariajose.perez` |
| 1009 ×2 (duplicate ID) | both skipped, error |
| (no EmployeeID) Pedro Ruiz | skipped, error |

Summary: `Created=6 Skipped=0 Errors=5`. A second run reports `Created=0 Skipped=6 Errors=5`.

---

## Migrating from v2.x

v2.x accounts have no `employeeID`, so a plain v3 run would not recognize them. To avoid duplicates:

1. Add the `EmployeeID` column to your CSV for every existing employee.
2. Preview: `.\create-users.ps1 -WhatIf`
3. Run with `.\create-users.ps1 -AdoptLegacyAccounts`

For each row without a match by ID, the script looks in the department OU for **exactly one** account with the same first and last name and no `employeeID`, and stamps the ID on it. Without the switch, such rows are skipped with a warning (never duplicated). If several accounts match, the row is reported as ambiguous and left for manual review.

> Adoption assumes that first name + last name + department identifies the same person. Review the log before and after.

---

## Security Notes

- Temporary passwords are written to `credentials.csv` in plaintext, **not** to `onboarding.log`, so the audit log can be shared safely. Both files are excluded from version control via `.gitignore`. Restrict access to `credentials.csv` and delete it once the credentials have been handed over.
- In regulated environments, replace it with a secure delivery channel (Azure Key Vault, Microsoft Graph encrypted email, or a PAW clipboard).

---

## Architecture Notes

- **Identity vs. label** — `employeeID` identifies the person; `sAMAccountName` and `DisplayName` are just names that must not collide.
- **Fail closed** — Lookups use `-ErrorAction Stop`; only a genuine "not found" means "does not exist".
- **No hardcoding** — Domain roots, paths and suffixes are resolved at runtime via `Get-ADDomain`.
- **The bridge to the cloud** — EmployeeID is also the usual correlation attribute between HR systems, on-premises AD and Microsoft Entra ID, so this provisioning logic extends naturally to hybrid scenarios via Entra Connect and the Microsoft Graph API.
- **Roadmap** — Move accounts when the department changes; Entra ID provisioning via `Microsoft.Graph`.

**Known limitation:** in `-WhatIf` mode no account is created, so username collisions between rows of the same CSV are not simulated.

---

## Changelog

- **v3.0.0** — EmployeeID-based identity, CSV pre-flight validation, legacy account adoption, ASCII-safe usernames (≤ 20 chars), guaranteed password complexity, credentials moved out of the audit log, base OU auto-creation, `-WhatIf`, exit codes.
- **v2.0.0** — Secure password generator, try/catch around AD writes, null-safe optional fields, domain auto-detection.

---

<details>
<summary>🌐 <b>Versión en Español</b></summary>
<br>

# Sistema de Incorporación Corporativa Automatizada

Una solución PowerShell lista para producción que automatiza el aprovisionamiento de usuarios en entornos de Active Directory. Los usuarios se identifican por su **EmployeeID** (un identificador de RRHH guardado en AD) y no por su nombre, de modo que el script puede ejecutarse tantas veces como haga falta sin duplicar ni omitir cuentas. Crea Unidades Organizativas dinámicamente, genera contraseñas criptográficamente seguras y mantiene un registro de auditoría centralizado.

> **La v3.0.0 es un cambio incompatible:** el CSV ahora exige la columna `EmployeeID`. Consulta [Migración desde la v2.x](#migración-desde-la-v2x).

---

## ¿Por qué EmployeeID?

Los nombres son etiquetas, no identidades. Comparar por nombre + OU (v2.x) falla en organizaciones reales:

| Situación | Por nombre (v2.x) | Por EmployeeID (v3.0) |
|---|---|---|
| Dos empleadas llamadas *Elena Gomez* en el mismo departamento | La segunda se omite en silencio como "ya existe" | Se aprovisionan las dos (`elena.gomez`, `elena.gomez1`) |
| Un empleado cambia de apellido | Se crea una cuenta duplicada | Se detecta por ID; un aviso indica la diferencia de nombre |
| Errata o cambio en la columna `Department` | Nueva OU y usuario duplicado | Se detecta por ID; un aviso indica la diferencia de departamento |
| Re-ejecutar el mismo CSV | Seguro solo si los nombres nunca colisionan | Idempotencia estricta |

`sAMAccountName` sigue siendo obligatorio en AD, pero ahora es solo *un nombre de inicio de sesión libre*. La identidad vive en `employeeID`.

> AD **no** impone unicidad sobre `employeeID`. Lo hace el script: rechaza IDs duplicados en el CSV antes de cambiar nada y avisa si un ID ya está asignado a varias cuentas en AD, en lugar de adivinar.

---

## Características Clave

- **Identidad por EmployeeID** — Una búsqueda en todo el dominio sobre el atributo `employeeID` decide si el usuario ya existe. Los ya aprovisionados se omiten: sin duplicados ni omisiones silenciosas.
- **Validación previa del CSV** — Se comprueban columnas obligatorias, formato del EmployeeID (1–16 caracteres: letras, dígitos, `-`, `_`) e IDs duplicados antes de tocar AD. Las filas inválidas se registran y se omiten sin abortar el lote.
- **Adopción de cuentas heredadas** — `-AdoptLegacyAccounts` asigna el EmployeeID a las cuentas creadas con la v2.x para que actualizar nunca genere duplicados.
- **Generación segura de nombres de usuario** — Acentos y espacios se normalizan a ASCII (`María José Pérez` → `mariajose.perez`), se limitan a 20 caracteres y se comprueba su unicidad entre *todos* los objetos de AD. Los homónimos reciben un sufijo numérico.
- **Creación dinámica de OUs** — Crea la OU base y las OUs de departamento que falten.
- **Contraseñas criptográficamente seguras** — 16 caracteres con `RandomNumberGenerator`, muestreo sin sesgo y al menos una minúscula, mayúscula, dígito y símbolo, de modo que siempre se cumple la política de complejidad de AD. Se aplica *"El usuario debe cambiar la contraseña en el próximo inicio de sesión"*.
- **Simulación** — `-WhatIf` muestra lo que ocurriría sin modificar AD.
- **Registro de auditoría centralizado** — Cada cambio, omisión, advertencia y error queda en `onboarding.log` con marca de tiempo y severidad, más un resumen final. Las contraseñas temporales **no** se escriben en este registro.
- **Manejo de errores robusto** — Cada fila se procesa en su propio `try/catch`. Una consulta fallida nunca se interpreta como "el usuario no existe", así que una caída de AD no puede provocar duplicados. El script termina con código `1` si alguna fila falló.
- **Auto-detección del dominio** — El DN del dominio y el sufijo UPN salen de `Get-ADDomain`; sin valores fijos en el código.

---

## Formato del CSV

| Columna | Obligatoria | Notas |
|---|---|---|
| `EmployeeID` | Sí | Identificador de RRHH único y estable. 1–16 caracteres: letras, dígitos, `-`, `_`. Conserva los ceros a la izquierda (guarda el CSV como texto/UTF-8; Excel puede eliminarlos). |
| `FirstName` | Sí | Admite acentos. |
| `LastName` | Sí | Admite acentos. |
| `Department` | Sí | Se convierte en `OU=<Department>,OU=Usuarios,<dominio>`. |
| `Title` | No | Los valores vacíos se gestionan de forma segura. |
| `Office` | No | Los valores vacíos se gestionan de forma segura. |

El archivo debe guardarse en **UTF-8**.

---

## Cómo Usarlo

**1. Clonar el repositorio**
```bash
git clone https://github.com/ricardolealpi/windows-server-automation.git
cd windows-server-automation/active-directory-onboarding
```

**2. Rellenar el CSV** según el formato anterior.

**3. Previsualizar los cambios (recomendado)**
```powershell
Set-ExecutionPolicy RemoteSigned -Scope Process
.\create-users.ps1 -WhatIf
```

**4. Ejecutar como Administrador en un DC o máquina con RSAT**
```powershell
.\create-users.ps1
```

**5. Revisar el registro y entregar las credenciales**
```powershell
Get-Content .\onboarding.log
Import-Csv .\credentials.csv   # contraseñas temporales de los usuarios creados en esta ejecución
```

### Parámetros

| Parámetro | Valor por defecto | Descripción |
|---|---|---|
| `-CsvPath` | `employees-template.csv` junto al script | Archivo de empleados. |
| `-BaseOUName` | `Usuarios` | OU raíz que contiene una OU hija por departamento. |
| `-CredentialPath` | `credentials.csv` junto al script | Dónde se guardan las contraseñas temporales. |
| `-AdoptLegacyAccounts` | desactivado | Asigna EmployeeID a cuentas de la v2.x (ver más abajo). |
| `-WhatIf` / `-Confirm` | — | Simulación / confirmación estándar de PowerShell. |

---

## Migración desde la v2.x

Las cuentas de la v2.x no tienen `employeeID`, así que una ejecución normal de la v3 no las reconocería. Para evitar duplicados:

1. Añade la columna `EmployeeID` al CSV para cada empleado existente.
2. Previsualiza: `.\create-users.ps1 -WhatIf`
3. Ejecuta con `.\create-users.ps1 -AdoptLegacyAccounts`

Para cada fila sin coincidencia por ID, el script busca en la OU del departamento **una única** cuenta con el mismo nombre y apellido y sin `employeeID`, y le asigna el ID. Sin el parámetro, esas filas se omiten con una advertencia (nunca se duplican). Si coinciden varias cuentas, la fila se reporta como ambigua y queda para revisión manual.

> La adopción asume que nombre + apellido + departamento identifican a la misma persona. Revisa el registro antes y después.

---

## Notas de Seguridad

- Las contraseñas temporales se escriben en texto plano en `credentials.csv`, **no** en `onboarding.log`, de modo que el registro de auditoría se pueda compartir. Ambos archivos se excluyen del control de versiones mediante `.gitignore`. Restringe el acceso a `credentials.csv` y bórralo cuando las credenciales se hayan entregado.
- En entornos regulados, sustitúyelo por un canal de entrega seguro (Azure Key Vault, correo cifrado con Microsoft Graph o un portapapeles PAW).

---

## Notas de Arquitectura

- **Identidad frente a etiqueta** — `employeeID` identifica a la persona; `sAMAccountName` y `DisplayName` son solo nombres que no deben colisionar.
- **Fallar de forma segura** — Las consultas usan `-ErrorAction Stop`; solo un "no encontrado" real significa "no existe".
- **Sin hardcoding** — Las rutas y sufijos de dominio se resuelven en tiempo de ejecución mediante `Get-ADDomain`.
- **El puente hacia la nube** — EmployeeID es también el atributo habitual de correlación entre sistemas de RRHH, AD local y Microsoft Entra ID, así que esta lógica se extiende de forma natural a escenarios híbridos con Entra Connect y Microsoft Graph API.
- **Hoja de ruta** — Mover cuentas cuando cambie el departamento; aprovisionamiento en Entra ID mediante `Microsoft.Graph`.

**Limitación conocida:** en modo `-WhatIf` no se crea ninguna cuenta, por lo que no se simulan las colisiones de nombre de usuario entre filas del mismo CSV.

</details>