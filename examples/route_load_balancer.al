// Load balancer using route dispatch
// Routes requests to backend servers based on request type

// Backend handlers - each returns a backend ID
fn handle_static(req: i64) (r: i64) { mut r = 40 }
fn handle_api(req: i64) (r: i64) { mut r = 10 }
fn handle_websocket(req: i64) (r: i64) { mut r = 20 }
fn handle_streaming(req: i64) (r: i64) { mut r = 30 }
fn handle_reject(req: i64) (r: i64) { mut r = 0 }

// Route: dispatch by request type
route LoadBalancer {
    req if req == 1 => handle_static,
    req if req == 2 => handle_api,
    req if req == 3 => handle_websocket,
    req if req == 4 => handle_streaming,
    _ => handle_reject
}

// Priority-based routing with weight thresholds
fn route_p0(req: i64) (r: i64) { mut r = 0 }
fn route_p1(req: i64) (r: i64) { mut r = 1 }
fn route_p2(req: i64) (r: i64) { mut r = 2 }
fn route_p3(req: i64) (r: i64) { mut r = 3 }

route PriorityRouter {
    req if req >= 1000 => route_p3,
    req if req >= 500 => route_p2,
    req if req >= 100 => route_p1,
    _ => route_p0
}

fn backend_name(id: i64) (r: string) {
    mut r = "Rejected"
    if id == 10 { mut r = "Backend-A" }
    if id == 20 { mut r = "Backend-B" }
    if id == 30 { mut r = "Backend-C" }
    if id == 40 { mut r = "Cache" }
}

fn main() (r: i32) {
    // Test load balancer
    __print_str_ln("=== Load Balancer ===")
    
    let r1 = LoadBalancer(1)
    __print_str_ln(__str_cat("Static    -> ", backend_name(r1)))
    
    let r2 = LoadBalancer(2)
    __print_str_ln(__str_cat("API       -> ", backend_name(r2)))
    
    let r3 = LoadBalancer(3)
    __print_str_ln(__str_cat("WebSocket -> ", backend_name(r3)))
    
    let r4 = LoadBalancer(4)
    __print_str_ln(__str_cat("Streaming -> ", backend_name(r4)))
    
    let r5 = LoadBalancer(99)
    __print_str_ln(__str_cat("Unknown   -> ", backend_name(r5)))
    
    // Test priority routing
    __print_str_ln("=== Priority Router ===")
    
    let p1 = PriorityRouter(50)
    let p2 = PriorityRouter(200)
    let p3 = PriorityRouter(700)
    let p4 = PriorityRouter(1500)
    
    __print_str_ln(__str_cat("Priority   50 -> P", __str_fmt_int(p1)))
    __print_str_ln(__str_cat("Priority  200 -> P", __str_fmt_int(p2)))
    __print_str_ln(__str_cat("Priority  700 -> P", __str_fmt_int(p3)))
    __print_str_ln(__str_cat("Priority 1500 -> P", __str_fmt_int(p4)))
    
    __print_str_ln("load balancer test passed")
    mut r = 0
}
