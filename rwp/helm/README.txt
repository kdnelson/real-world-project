
Overview of this directory:

Helm creates an ingress ALB controller, then directs calls to the UI chart.
UI chat then calls, as needed, other child chart services.
Each chart then becomes a pod, each with its own cluster IP.

Confirm helm app installations:

helm list
kubectl get pods,svc
kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller -f
kubectl get ingress
   Take http:// + address, and place into the browser
   Take http:// + address/topology, and place into the browser