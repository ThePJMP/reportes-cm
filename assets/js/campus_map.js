import L from "./leaflet_global"
import "../vendor/leaflet.markercluster"

// Mapa de campus: data-markers = [{name, lat, lng, detail}]. Sin imágenes de marcador:
// se usan círculos para no depender de archivos de Leaflet.
export const CampusMap = {
  mounted() {
    const markers = JSON.parse(this.el.dataset.markers || "[]")
    const map = L.map(this.el, {scrollWheelZoom: false})

    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap"
    }).addTo(map)

    // Con muchos campus cercanos, se agrupan y muestran el conteo; al acercar se separan.
    const cluster = L.markerClusterGroup({maxClusterRadius: 40})

    const points = markers.map(m => {
      const point = [m.lat, m.lng]
      L.circleMarker(point, {radius: 9, weight: 2, color: "#fff", fillColor: "#2563eb", fillOpacity: 0.9})
        .bindPopup(`<strong>${escapeHtml(m.name)}</strong><br>${escapeHtml(m.detail || "")}`)
        .addTo(cluster)
      return point
    })

    map.addLayer(cluster)

    if (points.length === 1) map.setView(points[0], 15)
    else map.fitBounds(points, {padding: [30, 30]})
  }
}

const escapeHtml = s => String(s).replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]))
