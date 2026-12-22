# Windows Server & Enterprise Automation Portfolio

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-blue?logo=powershell)
![Platform](https://img.shields.io/badge/Platform-Windows%20Server%202022-0078D4?logo=windows)
![Active Directory](https://img.shields.io/badge/Active%20Directory-Hybrid%20Identity-0078D4?logo=microsoft)
![Status](https://img.shields.io/badge/Status-Active-brightgreen)

Hardened, production-oriented automation scripts for Windows Server and Active Directory environments, built as part of my infrastructure portfolio. Each project targets real-world enterprise scenarios — identity management, systems administration, and hybrid cloud integration — on the path toward Azure Cloud Architecture.

---

## 📂 Projects

| Project | Version | Description | Stack |
|---|---|---|---|
| [Active Directory Corporate Onboarding](./active-directory-onboarding) | `v3.0.0` | Bulk user provisioning from UTF-8 CSV with `EmployeeID`-based idempotency, homonym/`UPN` collision resolution, protected dynamic OUs, CSPRNG passwords (separated NTFS-restricted export), single-DC pinning, `-WhatIf` dry-run, and UTF-8 audit logging | PowerShell · AD DS · Windows Server 2022 Core |

> More scripts are added regularly. Each one targets a real sysadmin scenario with defensive error handling, dry-run safety where applicable, and bilingual documentation.

---

## 🛡️ Standards & Security

- **Code & Documentation:** Source code, comments, and logs are written in English; each README provides full parity in English and Spanish.
- **Safe Automation Defaults:** Mutating scripts prioritize idempotency, explicit error handling (`-ErrorAction Stop` / `try/catch`), and `-WhatIf` simulation before changing directory state.
- **Secret Hygiene:** Runtime logs (`*.log`), exported credential files (`credentials.csv`, `*.clixml`), and real employee datasets (`*-prod.csv`, `*-real.csv`, `*-confidential.csv`) are excluded via `.gitignore`.

---

## 🧰 Tech Stack

- **Automation:** PowerShell 5.1 / 7
- **Directory Services:** Active Directory Domain Services (AD DS)
- **Cloud Bridge:** Microsoft Entra ID (formerly Azure AD), Entra Connect, Microsoft Graph (planned)
- **Infrastructure:** Windows Server 2022 Core (tested lab; scripts target 2012 R2–2025), VMware Fusion
- **Management:** RSAT, DNS; Group Policy and DHCP (planned in roadmap)

---

## 🎯 Roadmap

Upcoming projects planned for this repository:

- `ad-account-audit/` — Report on stale accounts, never-expiring passwords, and inactive users
- `disk-space-report/` — Multi-server disk usage report exported to HTML/CSV via CIM
- `gpo-backup/` — Automated Group Policy Object backup with timestamped versioning
- `entra-id-provisioning/` — Cloud-native user provisioning via Microsoft Graph API (PS module)

---

<details>
<summary>🌐 <b>Versión en Español</b></summary>
<br>

# Portafolio de Automatización de Windows Server y Entornos Empresariales

Scripts de automatización endurecidos y orientados a producción para entornos de Windows Server y Active Directory, desarrollados como parte de mi portafolio de infraestructura. Cada proyecto aborda escenarios empresariales reales — gestión de identidades, administración de sistemas e integración con la nube híbrida — en el camino hacia la Arquitectura Cloud en Azure.

---

## 📂 Proyectos

| Proyecto | Versión | Descripción | Stack |
|---|---|---|---|
| [Incorporación Corporativa en Active Directory](./active-directory-onboarding) | `v3.0.0` | Aprovisionamiento masivo de usuarios desde CSV en UTF-8 con idempotencia por `EmployeeID`, resolución de colisiones de homónimos y `UPN`, OUs dinámicas protegidas, contraseñas CSPRNG (exportación separada con ACL NTFS restringida), fijación a un único DC, simulación `-WhatIf` y registro de auditoría en UTF-8 | PowerShell · AD DS · Windows Server 2022 Core |

> Se añaden nuevos scripts de forma regular. Cada uno aborda un escenario real de administración de sistemas con manejo defensivo de errores, simulación segura cuando aplica y documentación bilingüe.

---

## 🛡️ Estándares y Seguridad

- **Código y Documentación:** El código fuente, los comentarios y los logs están en inglés; cada README mantiene paridad completa entre inglés y español.
- **Automatización Segura por Defecto:** Los scripts que aplican cambios priorizan la idempotencia, el manejo explícito de errores (`-ErrorAction Stop` / `try/catch`) y la simulación con `-WhatIf` antes de modificar el directorio.
- **Higiene de Secretos:** Los logs en tiempo de ejecución (`*.log`), archivos de credenciales exportados (`credentials.csv`, `*.clixml`) y datos reales de empleados (`*-prod.csv`, `*-real.csv`, `*-confidential.csv`) quedan excluidos mediante `.gitignore`.

---

## 🧰 Stack Tecnológico

- **Automatización:** PowerShell 5.1 / 7
- **Servicios de Directorio:** Active Directory Domain Services (AD DS)
- **Puente a la Nube:** Microsoft Entra ID (antes Azure AD), Entra Connect, Microsoft Graph (planificado)
- **Infraestructura:** Windows Server 2022 Core (laboratorio verificado; compatibilidad 2012 R2–2025), VMware Fusion
- **Gestión:** RSAT, DNS; Group Policy y DHCP (planificados en la hoja de ruta)

---

## 🎯 Hoja de Ruta

Próximos proyectos planificados para este repositorio:

- `ad-account-audit/` — Reporte de cuentas obsoletas, contraseñas que nunca caducan y usuarios inactivos
- `disk-space-report/` — Reporte de espacio en disco en múltiples servidores exportado a HTML/CSV vía CIM
- `gpo-backup/` — Backup automatizado de objetos de directiva de grupo con versionado por timestamp
- `entra-id-provisioning/` — Aprovisionamiento nativo en la nube mediante Microsoft Graph API (módulo PS)

*Mantenido por Ricardo Leal — IT Infrastructure & Systems Administration | Cloud & Hybrid Infrastructure | Azure · AD DS · PowerShell · ITIL*

</details>

---

*Maintained by Ricardo Leal — IT Infrastructure & Systems Administration | Cloud & Hybrid Infrastructure | Azure · AD DS · PowerShell · ITIL*
