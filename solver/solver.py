import os
import json
import math
import time
import boto3
import folium
from datetime import datetime, timezone
from ortools.constraint_solver import routing_enums_pb2
from ortools.constraint_solver import pywrapcp

s3 = boto3.client("s3", region_name=os.environ.get("AWS_REGION", "us-east-1"))
dynamodb = boto3.resource("dynamodb", region_name=os.environ.get("AWS_REGION", "us-east-1"))

BUCKET = os.environ["S3_BUCKET"]
TABLE_NAME = os.environ.get("DDB_TABLE", "VRPJobs")
JOB_ID = os.environ["JOB_ID"]


def haversine_meters(lat1, lon1, lat2, lon2):
    R = 6371000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return int(round(2 * R * math.atan2(math.sqrt(a), math.sqrt(1 - a))))


def build_matrices(locations, speed_mps=8.33):  # ~30 km/h nội đô
    n = len(locations)
    dist_matrix = [[0] * n for _ in range(n)]
    time_matrix = [[0] * n for _ in range(n)]
    for i in range(n):
        for j in range(n):
            if i != j:
                d = haversine_meters(
                    locations[i]["lat"], locations[i]["lon"],
                    locations[j]["lat"], locations[j]["lon"]
                )
                dist_matrix[i][j] = d
                time_matrix[i][j] = int(round(d / speed_mps)) + locations[i].get("service_time", 300)
    return dist_matrix, time_matrix


def solve_cvrptw(data):
    locations = [data["depot"]] + data["orders"]
    dist_matrix, time_matrix = build_matrices(locations)
    num_vehicles = data.get("num_vehicles", 3)
    vehicle_capacity = data.get("vehicle_capacity", 100)
    depot_index = 0

    manager = pywrapcp.RoutingIndexManager(len(locations), num_vehicles, depot_index)
    routing = pywrapcp.RoutingModel(manager)

    # 1. Chi phí quãng đường
    def distance_callback(from_index, to_index):
        return dist_matrix[manager.IndexToNode(from_index)][manager.IndexToNode(to_index)]

    transit_callback_index = routing.RegisterTransitCallback(distance_callback)
    routing.SetArcCostEvaluatorOfAllVehicles(transit_callback_index)

    # 2. Ràng buộc tải trọng (Capacity)
    demands = [0] + [o.get("demand", 10) for o in data["orders"]]
    def demand_callback(from_index):
        return demands[manager.IndexToNode(from_index)]

    demand_callback_index = routing.RegisterUnaryTransitCallback(demand_callback)
    routing.AddDimensionWithVehicleCapacity(
        demand_callback_index, 0, [vehicle_capacity] * num_vehicles, True, "Capacity"
    )

    # 3. Ràng buộc khung giờ (Time Window - tính bằng giây từ 00:00)
    def time_callback(from_index, to_index):
        return time_matrix[manager.IndexToNode(from_index)][manager.IndexToNode(to_index)]

    time_callback_index = routing.RegisterTransitCallback(time_callback)
    routing.AddDimension(time_callback_index, 3600, 86400, False, "Time")
    time_dimension = routing.GetDimensionOrDie("Time")

    for loc_idx, loc in enumerate(locations):
        index = manager.NodeToIndex(loc_idx)
        tw = loc.get("time_window", [0, 86400])
        time_dimension.CumulVar(index).SetRange(tw[0], tw[1])

    # Cấu hình chiến lược tìm kiếm
    search_params = pywrapcp.DefaultRoutingSearchParameters()
    search_params.first_solution_strategy = routing_enums_pb2.FirstSolutionStrategy.PATH_CHEAPEST_ARC
    search_params.local_search_metaheuristic = routing_enums_pb2.LocalSearchMetaheuristic.GUIDED_LOCAL_SEARCH
    search_params.time_limit.seconds = int(data.get("time_limit_sec", 10))

    t0 = time.time()
    solution = routing.SolveWithParameters(search_params)
    solve_time = round(time.time() - t0, 3)

    if not solution:
        raise RuntimeError("Khong tim thay nghiem kha thi cho bo rang buoc hien tai.")

    routes = []
    total_distance = 0
    for v_id in range(num_vehicles):
        index = routing.Start(v_id)
        route_nodes = []
        route_dist = 0
        route_load = 0
        while not routing.IsEnd(index):
            node = manager.IndexToNode(index)
            time_var = time_dimension.CumulVar(index)
            route_load += demands[node]
            route_nodes.append({
                "node_id": locations[node].get("id", f"node_{node}"),
                "lat": locations[node]["lat"],
                "lon": locations[node]["lon"],
                "load": route_load,
                "arrival_sec": solution.Min(time_var)
            })
            prev_index = index
            index = solution.Value(routing.NextVar(index))
            route_dist += routing.GetArcCostForVehicle(prev_index, index, v_id)

        # Thêm điểm về kho
        end_node = manager.IndexToNode(index)
        route_nodes.append({
            "node_id": locations[end_node].get("id", "depot"),
            "lat": locations[end_node]["lat"],
            "lon": locations[end_node]["lon"],
            "load": route_load,
            "arrival_sec": solution.Min(time_dimension.CumulVar(index))
        })

        if len(route_nodes) > 2:
            total_distance += route_dist
            routes.append({
                "vehicle_id": v_id,
                "distance_meters": route_dist,
                "total_load": route_load,
                "stops": route_nodes
            })

    return {
        "job_id": JOB_ID,
        "solve_time_sec": solve_time,
        "total_distance_meters": total_distance,
        "vehicles_used": len(routes),
        "routes": routes
    }


def render_map(depot, result, output_html_path):
    m = folium.Map(location=[depot["lat"], depot["lon"]], zoom_start=13)
    colors = ["blue", "red", "green", "purple", "orange", "darkred", "cadetblue"]

    folium.Marker(
        [depot["lat"], depot["lon"]],
        popup="Depot (Kho chính)",
        icon=folium.Icon(color="black", icon="home")
    ).add_to(m)

    for r in result["routes"]:
        color = colors[r["vehicle_id"] % len(colors)]
        coords = [[s["lat"], s["lon"]] for s in r["stops"]]
        folium.PolyLine(coords, color=color, weight=4, opacity=0.8, tooltip=f"Xe #{r['vehicle_id']}").add_to(m)
        for stop in r["stops"][1:-1]:
            folium.CircleMarker(
                [stop["lat"], stop["lon"]],
                radius=6, color=color, fill=True,
                popup=f"Đơn: {stop['node_id']} | Tải tích lũy: {stop['load']}"
            ).add_to(m)

    m.save(output_html_path)


def main():
    table = dynamodb.Table(TABLE_NAME)
    table.update_item(
        Key={"job_id": JOB_ID},
        UpdateExpression="SET #s = :s, updated_at = :t",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":s": "RUNNING", ":t": datetime.now(timezone.utc).isoformat()}
    )

    input_key = f"jobs/{JOB_ID}/input.json"
    obj = s3.get_object(Bucket=BUCKET, Key=input_key)
    data = json.loads(obj["Body"].read().decode("utf-8"))

    result = solve_cvrptw(data)

    result_key = f"jobs/{JOB_ID}/result.json"
    map_key = f"jobs/{JOB_ID}/map.html"
    local_map = f"/tmp/map_{JOB_ID}.html"

    render_map(data["depot"], result, local_map)

    s3.put_object(Bucket=BUCKET, Key=result_key, Body=json.dumps(result, indent=2), ContentType="application/json")
    s3.upload_file(local_map, BUCKET, map_key, ExtraArgs={"ContentType": "text/html"})

    table.update_item(
        Key={"job_id": JOB_ID},
        UpdateExpression="SET #s = :s, result_key = :rk, map_key = :mk, total_distance = :td, updated_at = :t",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={
            ":s": "SUCCEEDED",
            ":rk": result_key,
            ":mk": map_key,
            ":td": result["total_distance_meters"],
            ":t": datetime.now(timezone.utc).isoformat()
        }
    )
    print(f"Job {JOB_ID} SUCCEEDED. Distance: {result['total_distance_meters']}m")


if __name__ == "__main__":
    main()