// Catálogo fijo de departamentos. El id coincide con los dígitos 10 y 11 del CUI.
window.OrnatoCat = {
  DEPARTAMENTOS: [
    { id: 1, nombre: "Guatemala" }, { id: 2, nombre: "El Progreso" },
    { id: 3, nombre: "Sacatepéquez" }, { id: 4, nombre: "Chimaltenango" },
    { id: 5, nombre: "Escuintla" }, { id: 6, nombre: "Santa Rosa" },
    { id: 7, nombre: "Sololá" }, { id: 8, nombre: "Totonicapán" },
    { id: 9, nombre: "Quetzaltenango" }, { id: 10, nombre: "Suchitepéquez" },
    { id: 11, nombre: "Retalhuleu" }, { id: 12, nombre: "San Marcos" },
    { id: 13, nombre: "Huehuetenango" }, { id: 14, nombre: "Quiché" },
    { id: 15, nombre: "Baja Verapaz" }, { id: 16, nombre: "Alta Verapaz" },
    { id: 17, nombre: "Petén" }, { id: 18, nombre: "Izabal" },
    { id: 19, nombre: "Zacapa" }, { id: 20, nombre: "Chiquimula" },
    { id: 21, nombre: "Jalapa" }, { id: 22, nombre: "Jutiapa" }
  ],
  nombreDepartamento(id) {
    const d = this.DEPARTAMENTOS.find(x => x.id === Number(id));
    return d ? d.nombre : "";
  }
};
