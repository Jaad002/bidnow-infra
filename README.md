# bidnow-infra

Infraestructura de BidNow y guía para ponerla en marcha.

## Los repositorios

| Repositorio | Contenido | Cambia |
|---|---|---|
| [`bidnow-back`](https://github.com/Jaad002/bidnow-back) | Código, Dockerfile, chart de Helm y sus pipelines | A diario |
| [`bidnow-front`](https://github.com/Jaad002/bidnow-front) | Código y su pipeline | A diario |
| `bidnow-infra` (este) | Terraform, Ansible y Argo CD | De vez en cuando |

Los pipelines viven con el código que comprueban: GitHub solo ejecuta los de su propio
repositorio. El chart está en el back porque cambia con la aplicación.

Los repositorios se conectan por estos nombres; si cambias uno, cámbialo en ambos lados:

- Rama `gitops` del back, que lee `argocd/bidnow-*.yaml`.
- Secretos `bidnow/<entorno>/app` y `bidnow/<entorno>/externos` de AWS, que lee el chart.
- Cabecera `X-Bidnow-Env`, que pone CloudFront y comprueba el chart.
- Bases de datos y usuarios `bidnow_<entorno>`, que crea Ansible.

## El recorrido

```
            Navegador
                │ HTTPS
           CloudFront  (un dominio por entorno)
      ┌─────────┼──────────────┐
  front (S3)  fotos (S3)   /v1, /ws
                               │
                 EC2 con k3s: Traefik ─> pod de BidNow ─> RDS (MySQL)
                                                      └─> MongoDB Atlas (chat)
```

```
PR ─> tests, Sonar, Gitleaks, Semgrep, Helm ─> imagen ─> Trivy
merge en main ─> Docker Hub ─> rama "gitops" ─> Argo CD ─> staging
botón "Produccion" ─> la misma versión ─> Argo CD ─> producción
```

| Herramienta | Qué hace | Dónde |
|---|---|---|
| GitHub Actions | Comprueba y publica | `.github/workflows/` de cada repo |
| Terraform | Crea lo que hay en AWS | `terraform/` |
| Ansible | Configura la máquina por dentro | `ansible/` |
| Argo CD | Iguala el clúster con Git | `argocd/` y rama `gitops` del back |
| Prometheus y Grafana | Métricas y alertas | `argocd/monitoring.yaml` |
| Helm | Plantilla del despliegue | back: `deploy/chart/` |
| Bash y Python | Desplegar y comprobar | back: `deploy/gitops.sh`, `scripts/smoke.py` |

## Puesta en marcha

### 1. GitHub
Los tres repositorios son públicos: así las reglas de ramas son gratis. En este orden:

1. **Secretos del back** (*Settings > Secrets and variables > Actions*): `SONAR_TOKEN`,
   `DOCKERHUB_USERNAME` y `DOCKERHUB_TOKEN`. En SonarCloud, importa `bidnow-back`, desactiva
   *Automatic Analysis* y exige 80 % de cobertura en código nuevo.
2. **Subir el código.** El front, además, necesita la rama `develop`.
3. **Reglas de ramas**, después de subir: *Settings > Rules > Rulesets > New ruleset > Import a ruleset*,
   con los archivos de `.github/rulesets/` de cada repositorio.

| Regla | Por qué |
|---|---|
| Todo cambio entra por pull request, también los tuyos | Queda escrito qué cambió y por qué |
| Los controles tienen que estar en verde | No entra código roto ni con fallos de seguridad |
| No se puede borrar la rama ni reescribir su historial | Nadie pierde trabajo |
| Los comentarios de revisión se resuelven antes de fusionar | No se olvida ninguno |
| Una versión publicada no se cambia (back) | `1.2.0` es siempre el mismo código |

Las aprobaciones obligatorias están a 0 porque GitHub no deja aprobar tus propias pull requests. En un
equipo, pon 1 o más y activa *Require review from Code Owners*. La rama `gitops` no se protege: la
escriben los pipelines.

**Ajustes de cada repositorio** (*Settings*), que no se pueden importar:

- *General*: borrar las ramas al fusionarlas. En back e infra, permitir solo *squash*, con el título de la
  pull request como mensaje: release-please lee de ahí `feat:` y `fix:`.
- *Actions > General*: aprobar a mano los pipelines de cualquier colaborador externo. Solo en el back,
  permitir que Actions cree pull requests.
- *Advanced Security*: avisos de Dependabot y bloqueo de claves al subir (*push protection*).
- *Environments*: `production` limitado a la rama `main` y con tu aprobación.

### 2. AWS
1. Cuenta con MFA en el usuario raíz. Para trabajar, un usuario de IAM con MFA, `AdministratorAccess` y sin
   claves de acceso. No actives AWS Organizations (ni IAM Identity Center con organización): pasa la cuenta
   gratuita al plan de pago. Para entrar, con un permiso temporal de 12 horas como máximo:
   ```bash
   aws configure set region eu-west-1 --profile bidnow
   aws login --profile bidnow   # AWS CLI 2.32 o posterior
   export AWS_PROFILE=bidnow
   ```
2. Estado de Terraform y alerta de gasto (una sola vez):
   ```bash
   cd terraform/bootstrap
   terraform init && terraform apply -var alert_email=TU_CORREO
   ```
3. Infraestructura. Copia `terraform.tfvars.example` como `terraform.tfvars` y rellénalo:
   ```bash
   cd ../aws
   terraform init -backend-config="bucket=$(terraform -chdir=../bootstrap output -raw state_bucket)"
   terraform plan -out plan.tfplan   # léelo antes de seguir
   terraform apply plan.tfplan
   ```
4. Guarda las claves de servicios externos (MongoDB, SendGrid y remitente). El script las pide sin mostrarlas,
   comprueba que valen y las deja en AWS Secrets Manager:
   ```bash
   python3 scripts/guardar_claves.py staging      # y más adelante: production
   ```
   Para arrancar sin enviar correos, escribe `sin-correo` como clave de SendGrid.
   La base de MongoDB se crea en Atlas; permite allí solo la IP de `terraform output node_ip`.

### 3. Clúster
```bash
cd ansible
eval "$(aws configure export-credentials --profile bidnow --format env)"   # permiso de unos 15 minutos para Ansible
ansible-playbook -i "$(terraform -chdir=../terraform/aws output -raw node_ip)," -u ubuntu \
  --private-key ~/.ssh/bidnow site.yml   # la clave privada cuya mitad pública pusiste en terraform.tfvars
```

### 4. Conectar los pipelines
- Back: variable `STAGING_URL`, de `terraform output urls`.
- Front: entornos `staging` y `production` con lo que muestra `terraform output github_front_variables`, y
  dos variables de repositorio: `VITE_GOOGLE_CLIENT_ID` y `DEPLOY_ENABLED=true`, que enciende la publicación.
- En Google Cloud, añade los dos dominios de CloudFront como orígenes autorizados.

### Apagar para no gastar
```bash
./scripts/energia.sh apagar     # y luego: encender | estado
```
Conserva los datos y la instalación. Apagado se siguen pagando los discos, la dirección fija y los secretos.
AWS vuelve a encender sola la base de datos a los 7 días.

Para borrarlo todo: `terraform destroy` en `terraform/aws`. Antes hay que vaciar los buckets de fotos.
RDS deja una última copia (`bidnow-final`), que se paga hasta que la borres.

## El día a día

- **Cambiar la infraestructura:** PR en este repo, y al fusionarla `terraform plan` y `apply` a mano.
- **Publicar:** fusiona una PR en `main` del back; llega sola a staging.
- **Producción:** *Actions > Produccion > promover*. Comprueba staging y despliega esa misma versión.
- **Vuelta atrás:** el mismo workflow, opción *revertir*. No deshace cambios en la base de datos.
- **Versiones:** con commits `feat:` y `fix:`, release-please abre una PR con la versión y el changelog.
  Esa PR no lanza los controles por sí sola: ciérrala y vuelve a abrirla.
- **Cambiar la API:** primero `openapi.yaml`, luego los tests y el código. `OpenApiContractTest` falla
  si no coinciden.
- **Paneles**, a través de SSH, nunca publicados:
  ```bash
  ssh -L 8443:localhost:8443 ubuntu@IP sudo k3s kubectl -n argocd port-forward svc/argocd-server 8443:443
  ssh -L 3000:localhost:3000 ubuntu@IP sudo k3s kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
  ```

## Prácticas aplicadas

1. **Construir una vez**: se publica la imagen que se escaneó, y producción recibe la de staging.
2. **Nada de `latest`** en el clúster: cada despliegue indica el hash del commit.
3. **Mínimo privilegio**: contenedor sin root y disco de solo lectura; un rol de AWS por entorno.
4. **Sin claves de AWS en GitHub**: permisos temporales con OIDC.
5. **Contraseñas fuera del código y del estado de Terraform** (valores *write-only*).
6. **Despliegue sin corte**: el pod viejo no se quita hasta que el nuevo está sano.
7. **Todo se prueba antes**: Terraform con un AWS simulado y Helm en un Kubernetes temporal.

## Limitaciones conocidas

- **Una sola máquina**: si cae, cae todo. En una empresa serían varias, o EKS.
- **Una sola réplica**: el chat guarda las suscripciones en memoria.
- **CloudFront habla con la máquina por HTTP**: con dominio propio, poner HTTPS también ahí.
- **Las alertas no se envían a ningún sitio** hasta configurar un destino en Alertmanager.
- **MongoDB Atlas gratuito no tiene copias de seguridad.**
