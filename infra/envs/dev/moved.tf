# Refactorización: los nodos pasaron de recursos con for_each en el módulo compute
# a un submódulo por nodo (aísla el radio de impacto de destroy -target).
# Los bloques moved reubican el estado sin recrear las instancias.

moved {
  from = module.compute.aws_instance.app["nodo-a-1"]
  to   = module.compute.module.nodo["nodo-a-1"].aws_instance.this
}

moved {
  from = module.compute.aws_instance.app["nodo-b-1"]
  to   = module.compute.module.nodo["nodo-b-1"].aws_instance.this
}

moved {
  from = module.compute.aws_lb_target_group_attachment.app["nodo-a-1"]
  to   = module.compute.module.nodo["nodo-a-1"].aws_lb_target_group_attachment.this
}

moved {
  from = module.compute.aws_lb_target_group_attachment.app["nodo-b-1"]
  to   = module.compute.module.nodo["nodo-b-1"].aws_lb_target_group_attachment.this
}
