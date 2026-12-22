import csv
import random
import time
from pathlib import Path
from ortools.constraint_solver import pywrapcp, routing_enums_pb2

# 1. Hàm sinh dữ liệu CVRPTW giả lập cố định seed
def generate_instance(num_locations: int, seed: int = 42):
    rng = random.Random(seed + num_locations)
    # Tọa độ quanh TP.HCM hoặc lưới 0..5000m
    coords = [(rng.randint(0, 5000), rng.randint(0, 5000)) for _ in range(num_locations + 1)]
    
    # Ma trận khoảng cách Euclidean (m)
    dist_matrix = []
    for i in range(len(coords)):
        row = []
        for j in range(len(coords)):
            dx = coords[i][0] - coords[j][0]
            dy = coords[i][1] - coords[j][1]
            row.append(int((dx * dx + dy * dy) ** 0.5))
        dist_matrix.append(row)

    demands = [0] + [rng.randint(1, 5) for _ in range(num_locations)]
    # Time windows rộng rãi để đảm bảo luôn có lời giải hợp lệ (feasible)
    # Khung giờ phải đóng SAU thời điểm sớm nhất xe đi từ kho tới được điểm đó
    time_windows = [(0, 3000)]
    for i in range(1, num_locations + 1):
        start = rng.randint(0, 600)
        end = start + rng.randint(150, 350)
        time_windows.append((start, max(end, dist_matrix[0][i] // 10 + 300)))
    # Số xe gấp đôi mức tối thiểu theo tổng demand, để khung giờ không làm bài toán bế tắc
    num_vehicles = max(3, -(-sum(demands) * 2 // 20))
    vehicle_capacities = [20] * num_vehicles

    return {
        "distance_matrix": dist_matrix,
        "demands": demands,
        "time_windows": time_windows,
        "num_vehicles": num_vehicles,
        "vehicle_capacities": vehicle_capacities,
        "depot": 0,
    }

# 2. Hàm giải bằng OR-Tools theo strategy truyền vào
def solve_cvrptw(data, first_sol_name: str, use_gls: bool = True, time_limit_s: int = 10):
    manager = pywrapcp.RoutingIndexManager(
        len(data["distance_matrix"]), data["num_vehicles"], data["depot"]
    )
    routing = pywrapcp.RoutingModel(manager)

    def distance_callback(from_index, to_index):
        f = manager.IndexToNode(from_index)
        t = manager.IndexToNode(to_index)
        return data["distance_matrix"][f][t]

    transit_cb = routing.RegisterTransitCallback(distance_callback)
    routing.SetArcCostEvaluatorOfAllVehicles(transit_cb)

    # Ràng buộc tải trọng (Capacity)
    def demand_callback(from_index):
        return data["demands"][manager.IndexToNode(from_index)]

    demand_cb = routing.RegisterUnaryTransitCallback(demand_callback)
    routing.AddDimensionWithVehicleCapacity(
        demand_cb, 0, data["vehicle_capacities"], True, "Capacity"
    )

    # Ràng buộc thời gian (Time Window) — giả định 10m/đơn vị thời gian
    def time_callback(from_index, to_index):
        f = manager.IndexToNode(from_index)
        t = manager.IndexToNode(to_index)
        return data["distance_matrix"][f][t] // 10

    time_cb = routing.RegisterTransitCallback(time_callback)
    routing.AddDimension(time_cb, 3000, 3000, False, "Time")
    time_dim = routing.GetDimensionOrDie("Time")
    for idx, (tw_start, tw_end) in enumerate(data["time_windows"]):
        if idx == data["depot"]:
            continue
        time_dim.CumulVar(manager.NodeToIndex(idx)).SetRange(tw_start, tw_end)

    # Thiết lập Heuristic
    search_params = pywrapcp.DefaultRoutingSearchParameters()
    search_params.first_solution_strategy = getattr(
        routing_enums_pb2.FirstSolutionStrategy, first_sol_name
    )
    if use_gls:
        search_params.local_search_metaheuristic = (
            routing_enums_pb2.LocalSearchMetaheuristic.GUIDED_LOCAL_SEARCH
        )
    search_params.time_limit.seconds = time_limit_s

    start = time.perf_counter()
    solution = routing.SolveWithParameters(search_params)
    elapsed = time.perf_counter() - start

    if not solution:
        return {"status": "NO_SOLUTION", "total_distance_m": None, "vehicles_used": 0, "runtime_s": round(elapsed, 3)}

    total_dist = 0
    vehicles_used = 0
    for v in range(data["num_vehicles"]):
        index = routing.Start(v)
        route_dist = 0
        steps = 0
        while not routing.IsEnd(index):
            prev = index
            index = solution.Value(routing.NextVar(index))
            route_dist += routing.GetArcCostForVehicle(prev, index, v)
            steps += 1
        if steps > 1:
            vehicles_used += 1
        total_dist += route_dist

    return {
        "status": "OK",
        "total_distance_m": total_dist,
        "vehicles_used": vehicles_used,
        "runtime_s": round(elapsed, 3),
    }

def main():
    out_dir = Path("evidence")
    out_dir.mkdir(parents=True, exist_ok=True)
    csv_path = out_dir / "benchmark_results.csv"
    md_path = out_dir / "benchmark.md"

    sizes = [20, 30, 40, 50]
    strategies = [
        ("PATH_CHEAPEST_ARC", False),
        ("PATH_CHEAPEST_ARC", True),
        ("SAVINGS", True),
        ("PARALLEL_CHEAPEST_INSERTION", True),
    ]

    rows = []
    for n in sizes:
        data = generate_instance(n, seed=42)
        for strat, use_gls in strategies:
            label = f"{strat} + GLS" if use_gls else f"{strat} (only)"
            res = solve_cvrptw(data, strat, use_gls=use_gls, time_limit_s=10)
            row = {
                "N_points": n,
                "strategy": label,
                "vehicles_used": res["vehicles_used"],
                "total_distance_m": res["total_distance_m"],
                "runtime_s": res["runtime_s"],
                "status": res["status"],
            }
            rows.append(row)
            print(row)

    with csv_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)

    with md_path.open("w", encoding="utf-8") as f:
        f.write("# Benchmark Heuristic CVRPTW (20-50 điểm)\n\n")
        f.write("| N điểm | Heuristic | Số xe dùng | Tổng quãng đường (m) | Thời gian (s) | Trạng thái |\n")
        f.write("|---:|---|---:|---:|---:|---|\n")
        for r in rows:
            f.write(
                f"| {r['N_points']} | {r['strategy']} | {r['vehicles_used']} | "
                f"{r['total_distance_m']} | {r['runtime_s']} | {r['status']} |\n"
            )

    print(f"\nĐã lưu kết quả vào {csv_path} và {md_path}")

if __name__ == "__main__":
    main()