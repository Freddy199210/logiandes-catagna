/*
 * LogiAndes - modelo C4 (Structurizr DSL)
 * Generado por c4_modelo.py: edite el modelo en ese archivo y vuelva a generarlo.
 * Vista previa: docker run -it --rm -p 8080:8080 -v ${PWD}:/usr/local/structurizr structurizr/lite
 */
workspace "LogiAndes" "Arquitectura inicial de la plataforma en la nube de LogiAndes" {

    !identifiers hierarchical

    model {
        cliente = person "Cliente corporativo" "Registra pedidos y sigue sus envíos."
        operador = person "Operador de despacho" "Asigna rutas y vigila la flota."
        conductor = person "Conductor" "Reporta posiciones y pruebas de entrega."
        analista = person "Analista de facturación" "Resuelve comprobantes rechazados."
        erp = softwareSystem "ERP del cliente" "Sistema del cliente que crea pedidos por API." {
            tags "Externo"
        }
        sri = softwareSystem "Servicio web del SRI" "Recibe y autoriza comprobantes electrónicos." {
            tags "Externo"
        }
        correo = softwareSystem "Servicio de correo" "Envía notificaciones y comprobantes." {
            tags "Externo"
        }
        mapas = softwareSystem "Proveedor de mapas" "Teselas y geocodificación." {
            tags "Externo"
        }
        logiandes = softwareSystem "Plataforma LogiAndes" "Pedidos, rastreo de flota, facturación electrónica y portal para clientes y operadores." {
            app = container "App móvil del conductor" "Envía posiciones cada 30 s; guarda 24 h sin cobertura." "Android, Kotlin" {
            }
            portal = container "Portal web" "SPA para clientes, operadores y analistas." "React, CloudFront + S3" {
                tags "Redundante"
            }
            idp = container "Proveedor de identidad" "Usuarios, roles y tokens JWT." "Amazon Cognito, OIDC" {
                tags "Redundante"
            }
            alb = container "Balanceador de aplicaciones" "TLS 1.2+ y enrutamiento por ruta: /api/pedidos, /api/rastreo, /api/facturacion." "AWS ALB" {
                tags "Redundante"
            }
            pedidos = container "Servicio de Pedidos" "Alta, consulta y estados de pedidos; prueba de entrega con URL prefirmada." "Java 21, Spring Boot, Docker" {
                tags "Redundante"
            }
            rastreo = container "Servicio de Rastreo" "API de ingesta (HTTP 202), consumidor por lotes y consulta de posiciones." "Java 21, Spring Boot, Docker" {
                tags "Redundante"
            }
            facturacion = container "Servicio de Facturación" "Genera, firma y envía comprobantes; reintentos idempotentes." "Java 21, Spring Boot, Docker" {
                tags "Redundante"
            }
            cola_gps = container "Cola de posiciones" "posiciones-gps; retención 4 días; DLQ." "Amazon SQS estándar" {
                tags "Cola" "Redundante"
            }
            cola_fact = container "Cola de comprobantes" "comprobantes.fifo: evento «pedido entregado», deduplicación y DLQ." "Amazon SQS FIFO" {
                tags "Cola" "Redundante"
            }
            bd_trans = container "Base transaccional" "Esquemas pedidos y facturacion. Primaria + réplica." "PostgreSQL 16, EC2" {
                tags "Base de datos" "Redundante"
            }
            bd_rastreo = container "Base de rastreo" "Serie temporal de posiciones. WAL cada 5 min a us-east-1." "PostgreSQL 16 + TimescaleDB" {
                tags "Base de datos" "SPOF"
            }
            objetos = container "Almacén de objetos" "XML/PDF de comprobantes y fotos de entrega. Versionado + Object Lock." "Amazon S3" {
                tags "Base de datos" "Redundante"
            }
            observabilidad = container "Observabilidad" "Métricas de SLI, registros y alertas por tasa de consumo." "Prometheus, Grafana, Loki" {
                tags "SPOF"
            }
            respaldo = container "Bucket de respaldos (DR)" "WAL y respaldos de ambas bases y réplica de objetos para desastre regional." "Amazon S3, us-east-1" {
                tags "Base de datos" "Redundante"
            }
        }

        # Relaciones de contenedores (las de contexto se derivan automáticamente)
        conductor -> logiandes.app "Usa" ""
        cliente -> logiandes.portal "Usa" "HTTPS"
        operador -> logiandes.portal "Usa" "HTTPS"
        analista -> logiandes.portal "Usa" "HTTPS"
        logiandes.portal -> logiandes.idp "Autentica" "OIDC/HTTPS"
        logiandes.portal -> mapas "Carga teselas" "HTTPS"
        logiandes.portal -> logiandes.alb "Llama a la API" "HTTPS/JSON"
        logiandes.app -> logiandes.alb "Envía posiciones y entregas" "HTTPS/JSON, JWT"
        erp -> logiandes.alb "Crea pedidos" "REST/HTTPS, OAuth 2.0"
        logiandes.alb -> logiandes.rastreo "/api/rastreo" "HTTP"
        logiandes.alb -> logiandes.pedidos "/api/pedidos" "HTTP"
        logiandes.alb -> logiandes.facturacion "/api/facturacion" "HTTP"
        logiandes.rastreo -> logiandes.cola_gps "Publica y consume" "SQS/HTTPS"
        logiandes.cola_gps -> logiandes.rastreo "Entrega mensajes al consumidor" "SQS/HTTPS"
        logiandes.rastreo -> logiandes.bd_rastreo "Escribe por lotes y consulta" "JDBC/TLS"
        logiandes.pedidos -> logiandes.cola_fact "Publica" "SQS"
        logiandes.cola_fact -> logiandes.facturacion "Consume" "SQS"
        logiandes.pedidos -> logiandes.bd_trans "Lee y escribe" "JDBC/TLS"
        logiandes.facturacion -> logiandes.bd_trans "Lee y escribe" "JDBC/TLS"
        logiandes.facturacion -> logiandes.objetos "Guarda XML/PDF" "HTTPS"
        logiandes.facturacion -> sri "Autoriza comprobantes" "SOAP/HTTPS vía NAT"
        logiandes.facturacion -> correo "Envía comprobantes" "API SES/HTTPS"
        logiandes.bd_trans -> logiandes.respaldo "Archiva WAL cada 60 s y respaldos (WAL-G)" "HTTPS"
        logiandes.objetos -> logiandes.respaldo "Replica objetos (CRR + RTC)" "HTTPS"
    }

    views {
        systemContext logiandes "Contexto" {
            include *
            autoLayout tb
            title "LogiAndes - Diagrama de contexto (C4 nivel 1)"
        }
        container logiandes "Contenedores" {
            include *
            autoLayout tb
            title "LogiAndes - Diagrama de contenedores (C4 nivel 2)"
        }
        styles {
            element "Person" {
                shape Person
                background #08427B
                color #ffffff
            }
            element "Software System" {
                background #1168BD
                color #ffffff
            }
            element "Externo" {
                background #8C8C8C
            }
            element "Container" {
                background #438DD5
                color #ffffff
            }
            element "Base de datos" {
                shape Cylinder
            }
            element "Cola" {
                shape Pipe
            }
            element "Redundante" {
                stroke #2E9E44
                strokeWidth 6
            }
            element "SPOF" {
                stroke #D62728
                strokeWidth 6
                border dashed
            }
        }
    }
}
