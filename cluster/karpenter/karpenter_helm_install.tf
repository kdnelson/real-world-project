resource "helm_release" "karpenter" {
  name       = "karpenter"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  version    = "1.8.2"
  namespace  = "kube-system"
  create_namespace = false

  set = [
    {
    name  = "settings.clusterName"
    value = data.terraform_remote_state.eks.outputs.eks_cluster_name
    },
    {
    name  = "settings.clusterEndpoint"
    value = data.terraform_remote_state.eks.outputs.eks_cluster_endpoint
    },
    {
    name  = "settings.interruptionQueue"
    value = aws_sqs_queue.karpenter_interruption.name
    },    
    {
      name  = "serviceAccount.name"
      value = "karpenter"
    },
    {
      name  = "serviceAccount.create"
      value = "true"
    }
  ]

  # Ensure IAM Role + Pod Identity are created before Helm deploys Karpenter
  depends_on = [
    aws_iam_role.karpenter_controller,
    aws_iam_policy.karpenter_controller,
    aws_iam_role_policy_attachment.karpenter_controller_attach,
    aws_eks_pod_identity_association.karpenter,
    aws_eks_access_entry.karpenter_node_access,
    aws_sqs_queue.karpenter_interruption
  ]  
}

output "karpenter_helm_metadata" {
  description = "Metadata for Karpenter Controller Helm release"
  value       = helm_release.karpenter.metadata
}
