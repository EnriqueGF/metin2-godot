#if defined(__GRANNY_VERSION__) && __GRANNY_VERSION__ != 4
#error "This extractor requires the recovered Granny 2.4 ABI (__GRANNY_VERSION__=4)"
#endif
#ifndef __GRANNY_VERSION__
#define __GRANNY_VERSION__ 4
#endif
#include "granny.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace {

struct PNT3322Vertex {
    granny_real32 Position[3];
    granny_real32 Normal[3];
    granny_real32 UV0[2];
    granny_real32 UV1[2];
};

static_assert(sizeof(PNT3322Vertex) == sizeof(granny_real32) * 10,
              "PNT3322Vertex must be tightly packed");

granny_data_type_definition PNT3322VertexType[] = {
    {GrannyReal32Member, const_cast<char*>(GrannyVertexPositionName), nullptr, 3, {0, 0, 0}, 0},
    {GrannyReal32Member, const_cast<char*>(GrannyVertexNormalName), nullptr, 3, {0, 0, 0}, 0},
    {GrannyReal32Member, const_cast<char*>(GrannyVertexTextureCoordinatesName "0"), nullptr, 2,
     {0, 0, 0}, 0},
    {GrannyReal32Member, const_cast<char*>(GrannyVertexTextureCoordinatesName "1"), nullptr, 2,
     {0, 0, 0}, 0},
    {GrannyEndMember, nullptr, nullptr, 0, {0, 0, 0}, 0}
};

struct VertexMemberInfo {
    std::string name;
    int type = 0;
    int array_width = 0;
    int component_count = 0;
};

struct MaterialInfo {
    int binding_index = -1;
    std::string source_name;
    std::string obj_name;
    std::string direct_texture;
    std::string diffuse_texture;
    std::string opacity_texture;
    std::string map_kd;
    bool uses_eter_blend_maps = false;
};

struct TriangleGroupInfo {
    int material_index = -1;
    int first_triangle = 0;
    int triangle_count = 0;
};

struct MeshInfo {
    std::string source_name;
    std::string obj_name;
    bool rigid = false;
    bool double_sided_from_2x_name = false;
    bool has_uv0 = false;
    bool has_uv1 = false;
    int source_bytes_per_index = 0;
    std::vector<VertexMemberInfo> source_vertex_layout;
    std::vector<PNT3322Vertex> vertices;
    std::vector<std::uint32_t> indices;
    std::vector<MaterialInfo> materials;
    std::vector<TriangleGroupInfo> triangle_groups;
    std::vector<int> triangle_materials;
};

class GrannyFileHandle {
public:
    explicit GrannyFileHandle(granny_file* file) : file_(file) {}
    ~GrannyFileHandle() {
        if (file_ != nullptr) {
            GrannyFreeFile(file_);
        }
    }

    GrannyFileHandle(const GrannyFileHandle&) = delete;
    GrannyFileHandle& operator=(const GrannyFileHandle&) = delete;

    granny_file* get() const { return file_; }

private:
    granny_file* file_;
};

GRANNY_CALLBACK(void) GrannyLog(
    granny_log_message_type type,
    granny_log_message_origin origin,
    char const* message,
    void*) {
    std::cerr << "[granny type=" << static_cast<int>(type)
              << " origin=" << static_cast<int>(origin) << "] ";
    std::cerr << (message != nullptr ? message : "(no message)") << '\n';
}

std::string SafeCString(char const* value) {
    return value != nullptr ? std::string(value) : std::string();
}

std::string JsonEscape(const std::string& value) {
    std::ostringstream out;
    out << std::hex << std::setfill('0');
    for (unsigned char ch : value) {
        switch (ch) {
            case '"': out << "\\\""; break;
            case '\\': out << "\\\\"; break;
            case '\b': out << "\\b"; break;
            case '\f': out << "\\f"; break;
            case '\n': out << "\\n"; break;
            case '\r': out << "\\r"; break;
            case '\t': out << "\\t"; break;
            default:
                if (ch < 0x20 || ch >= 0x80) {
                    // Granny strings in this client are byte strings, not guaranteed UTF-8.
                    out << "\\u00" << std::setw(2) << static_cast<unsigned int>(ch);
                } else {
                    out << static_cast<char>(ch);
                }
                break;
        }
    }
    return out.str();
}

std::string ObjToken(const std::string& value, const std::string& fallback) {
    std::string result;
    result.reserve(value.size());
    for (unsigned char ch : value) {
        const bool allowed = (ch >= 'a' && ch <= 'z') ||
                             (ch >= 'A' && ch <= 'Z') ||
                             (ch >= '0' && ch <= '9') ||
                             ch == '_' || ch == '-' || ch == '.';
        result.push_back(allowed ? static_cast<char>(ch) : '_');
    }
    return result.empty() ? fallback : result;
}

std::string MtlTexturePath(const std::string& value) {
    std::string result = value;
    std::replace(result.begin(), result.end(), '\\', '/');
    std::replace(result.begin(), result.end(), '\r', '_');
    std::replace(result.begin(), result.end(), '\n', '_');
    return result;
}

bool AsciiStartsWithInsensitive(const std::string& value, const char* prefix) {
    for (std::size_t index = 0; prefix[index] != '\0'; ++index) {
        if (index >= value.size()) {
            return false;
        }
        unsigned char left = static_cast<unsigned char>(value[index]);
        unsigned char right = static_cast<unsigned char>(prefix[index]);
        if (left >= 'A' && left <= 'Z') left = static_cast<unsigned char>(left - 'A' + 'a');
        if (right >= 'A' && right <= 'Z') right = static_cast<unsigned char>(right - 'A' + 'a');
        if (left != right) {
            return false;
        }
    }
    return true;
}

std::vector<VertexMemberInfo> ReadVertexLayout(granny_data_type_definition const* layout) {
    if (layout == nullptr) {
        throw std::runtime_error("mesh has no source vertex layout");
    }

    std::vector<VertexMemberInfo> result;
    for (int index = 0; index < 256; ++index) {
        granny_data_type_definition const& member = layout[index];
        if (member.Type == GrannyEndMember) {
            return result;
        }
        if (member.ArrayWidth < 0) {
            throw std::runtime_error("source vertex layout has a negative array width");
        }

        VertexMemberInfo info;
        info.name = SafeCString(member.Name);
        info.type = static_cast<int>(member.Type);
        info.array_width = member.ArrayWidth;
        info.component_count = member.ArrayWidth > 0 ? member.ArrayWidth : 1;
        result.push_back(info);
    }
    throw std::runtime_error("source vertex layout is not terminated within 256 members");
}

bool LayoutHasMember(const std::vector<VertexMemberInfo>& layout, const char* name) {
    for (const VertexMemberInfo& member : layout) {
        if (member.name == name) {
            return true;
        }
    }
    return false;
}

std::vector<unsigned char> ReadInput(const fs::path& path) {
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    if (!input) {
        throw std::runtime_error("cannot open input: " + path.string());
    }

    const std::streamoff length = input.tellg();
    if (length <= 0) {
        throw std::runtime_error("input is empty or its length cannot be read");
    }
    if (length > static_cast<std::streamoff>(std::numeric_limits<granny_int32x>::max())) {
        throw std::runtime_error("input is larger than the Granny 2.4 memory API limit");
    }

    std::vector<unsigned char> bytes(static_cast<std::size_t>(length));
    input.seekg(0, std::ios::beg);
    input.read(reinterpret_cast<char*>(bytes.data()), length);
    if (!input || input.gcount() != length) {
        throw std::runtime_error("short read while loading input");
    }
    return bytes;
}

std::string TexturePath(granny_texture const* texture) {
    return texture != nullptr ? SafeCString(texture->FromFileName) : std::string();
}

MaterialInfo ReadMaterial(granny_material* material, int mesh_index, int binding_index) {
    MaterialInfo result;
    result.binding_index = binding_index;
    result.source_name = material != nullptr ? SafeCString(material->Name) : std::string();

    std::ostringstream fallback;
    fallback << "mesh_" << std::setw(3) << std::setfill('0') << mesh_index
             << "_material_" << std::setw(3) << binding_index;
    result.obj_name = fallback.str() + "_" + ObjToken(result.source_name, "unnamed");

    if (material != nullptr) {
        if (material->MapCount < 0 || (material->MapCount > 0 && material->Maps == nullptr)) {
            throw std::runtime_error("material has an invalid map array");
        }
        result.direct_texture = TexturePath(material->Texture);
        const bool blend_layout = material->MapCount > 1 &&
                                  AsciiStartsWithInsensitive(result.source_name, "Blend") &&
                                  material->Maps[0].Material != nullptr &&
                                  material->Maps[1].Material != nullptr;
        if (blend_layout) {
            // Match CGrannyMaterial::CreateFromGrannyMaterialPointer: Blend materials
            // store color and alpha as diffuse textures in child maps 0 and 1.
            result.uses_eter_blend_maps = true;
            result.diffuse_texture = TexturePath(GrannyGetMaterialTextureByType(
                material->Maps[0].Material, GrannyDiffuseColorTexture));
            result.opacity_texture = TexturePath(GrannyGetMaterialTextureByType(
                material->Maps[1].Material, GrannyDiffuseColorTexture));
        } else {
            result.diffuse_texture = TexturePath(
                GrannyGetMaterialTextureByType(material, GrannyDiffuseColorTexture));
            result.opacity_texture = TexturePath(
                GrannyGetMaterialTextureByType(material, GrannyOpacityTexture));
        }
    }
    result.map_kd = !result.diffuse_texture.empty()
        ? result.diffuse_texture
        : result.direct_texture;
    return result;
}

void ValidateVertex(const PNT3322Vertex& vertex, int mesh_index, int vertex_index) {
    const float values[] = {
        vertex.Position[0], vertex.Position[1], vertex.Position[2],
        vertex.Normal[0], vertex.Normal[1], vertex.Normal[2],
        vertex.UV0[0], vertex.UV0[1],
        vertex.UV1[0], vertex.UV1[1]
    };
    for (float value : values) {
        if (!std::isfinite(value)) {
            std::ostringstream error;
            error << "mesh " << mesh_index << " vertex " << vertex_index
                  << " contains a non-finite component";
            throw std::runtime_error(error.str());
        }
    }
}

void RequireFinite(granny_real32 value, const char* context) {
    if (!std::isfinite(value)) {
        throw std::runtime_error(std::string(context) + " contains a non-finite component");
    }
}

void ValidateVec3(const granny_real32* value, const char* context) {
    RequireFinite(value[0], context);
    RequireFinite(value[1], context);
    RequireFinite(value[2], context);
}

void ValidateTransform(const granny_transform& transform) {
    ValidateVec3(transform.Position, "model initial position");
    for (granny_real32 value : transform.Orientation) {
        RequireFinite(value, "model initial orientation");
    }
    for (const granny_triple& row : transform.ScaleShear) {
        ValidateVec3(row, "model initial scale/shear");
    }
}

void ValidateMetadata(granny_file_info const* info) {
    if (info->ArtToolInfo != nullptr) {
        const granny_art_tool_info& art = *info->ArtToolInfo;
        RequireFinite(art.UnitsPerMeter, "art-tool units-per-meter");
        ValidateVec3(art.Origin, "art-tool origin");
        ValidateVec3(art.RightVector, "art-tool right vector");
        ValidateVec3(art.UpVector, "art-tool up vector");
        ValidateVec3(art.BackVector, "art-tool back vector");
    }
    for (int model_index = 0; model_index < info->ModelCount; ++model_index) {
        granny_model const* model = info->Models[model_index];
        if (model == nullptr) {
            continue;
        }
        if (model->MeshBindingCount < 0 ||
            (model->MeshBindingCount > 0 && model->MeshBindings == nullptr)) {
            throw std::runtime_error("model has an invalid mesh-binding array");
        }
        ValidateTransform(model->InitialPlacement);
    }
}

MeshInfo ReadMesh(granny_mesh* mesh, int mesh_index) {
    if (mesh == nullptr) {
        throw std::runtime_error("file contains a null mesh pointer");
    }

    MeshInfo result;
    result.source_name = SafeCString(mesh->Name);
    result.double_sided_from_2x_name = result.source_name.size() >= 2 &&
                                       result.source_name[0] == '2' &&
                                       result.source_name[1] == 'x';
    result.source_vertex_layout = ReadVertexLayout(GrannyGetMeshVertexType(mesh));
    result.has_uv0 = LayoutHasMember(
        result.source_vertex_layout, GrannyVertexTextureCoordinatesName "0") ||
        LayoutHasMember(result.source_vertex_layout, GrannyVertexTextureCoordinatesName);
    result.has_uv1 = LayoutHasMember(
        result.source_vertex_layout, GrannyVertexTextureCoordinatesName "1");
    {
        std::ostringstream prefix;
        prefix << "mesh_" << std::setw(3) << std::setfill('0') << mesh_index << '_';
        result.obj_name = prefix.str() + ObjToken(result.source_name, "unnamed");
    }
    result.rigid = GrannyMeshIsRigid(mesh);
    if (!result.rigid) {
        std::ostringstream error;
        error << "mesh " << mesh_index << " (" << result.source_name
              << ") is deformable; this static-only spike refuses to export bind-pose data";
        throw std::runtime_error(error.str());
    }

    const granny_int32x vertex_count = GrannyGetMeshVertexCount(mesh);
    const granny_int32x index_count = GrannyGetMeshIndexCount(mesh);
    result.source_bytes_per_index = GrannyGetMeshBytesPerIndex(mesh);
    if (vertex_count < 0 || index_count < 0) {
        throw std::runtime_error("mesh reports a negative vertex or index count");
    }
    if ((index_count % 3) != 0) {
        throw std::runtime_error("mesh index count is not divisible by three");
    }
    if (index_count > 0 &&
        result.source_bytes_per_index != 2 && result.source_bytes_per_index != 4) {
        throw std::runtime_error("mesh uses an unsupported source index width");
    }

    result.vertices.assign(static_cast<std::size_t>(vertex_count), PNT3322Vertex{});
    result.indices.resize(static_cast<std::size_t>(index_count));
    if (vertex_count > 0) {
        GrannyCopyMeshVertices(mesh, PNT3322VertexType, result.vertices.data());
    }
    if (index_count > 0) {
        GrannyCopyMeshIndices(mesh, 4, result.indices.data());
    }

    for (int vertex_index = 0; vertex_index < vertex_count; ++vertex_index) {
        ValidateVertex(result.vertices[static_cast<std::size_t>(vertex_index)], mesh_index, vertex_index);
    }
    for (std::uint32_t index : result.indices) {
        if (index >= static_cast<std::uint32_t>(vertex_count)) {
            throw std::runtime_error("mesh contains an out-of-range vertex index");
        }
    }

    if (mesh->MaterialBindingCount < 0 ||
        (mesh->MaterialBindingCount > 0 && mesh->MaterialBindings == nullptr)) {
        throw std::runtime_error("mesh has invalid material bindings");
    }
    result.materials.reserve(static_cast<std::size_t>(mesh->MaterialBindingCount));
    for (int material_index = 0; material_index < mesh->MaterialBindingCount; ++material_index) {
        result.materials.push_back(ReadMaterial(
            mesh->MaterialBindings[material_index].Material, mesh_index, material_index));
    }

    const granny_int32x group_count = GrannyGetMeshTriangleGroupCount(mesh);
    if (group_count < 0) {
        throw std::runtime_error("mesh reports a negative triangle-group count");
    }
    granny_tri_material_group* groups = GrannyGetMeshTriangleGroups(mesh);
    if (group_count > 0 && groups == nullptr) {
        throw std::runtime_error("mesh reports triangle groups but returns no group array");
    }

    const int triangle_count = index_count / 3;
    result.triangle_materials.assign(static_cast<std::size_t>(triangle_count), -1);
    std::vector<bool> triangle_assigned(static_cast<std::size_t>(triangle_count), false);
    result.triangle_groups.reserve(static_cast<std::size_t>(group_count));
    for (int group_index = 0; group_index < group_count; ++group_index) {
        const granny_tri_material_group& source = groups[group_index];
        if (source.TriFirst < 0 || source.TriCount < 0 ||
            source.TriFirst > triangle_count || source.TriCount > triangle_count - source.TriFirst) {
            throw std::runtime_error("mesh contains an out-of-range triangle group");
        }

        TriangleGroupInfo group;
        group.material_index = source.MaterialIndex;
        group.first_triangle = source.TriFirst;
        group.triangle_count = source.TriCount;
        result.triangle_groups.push_back(group);

        const int safe_material = source.MaterialIndex >= 0 &&
                                  source.MaterialIndex < mesh->MaterialBindingCount
            ? source.MaterialIndex
            : -1;
        for (int triangle = source.TriFirst;
             triangle < source.TriFirst + source.TriCount;
             ++triangle) {
            const std::size_t triangle_offset = static_cast<std::size_t>(triangle);
            if (triangle_assigned[triangle_offset]) {
                throw std::runtime_error("mesh contains overlapping triangle groups");
            }
            triangle_assigned[triangle_offset] = true;
            result.triangle_materials[triangle_offset] = safe_material;
        }
    }

    return result;
}

int FindMeshIndex(granny_file_info const* info, granny_mesh const* mesh) {
    for (int index = 0; index < info->MeshCount; ++index) {
        if (info->Meshes[index] == mesh) {
            return index;
        }
    }
    return -1;
}

void WriteObj(const fs::path& path, const fs::path& mtl_path,
              const std::vector<MeshInfo>& meshes) {
    std::ofstream out(path, std::ios::binary);
    if (!out) {
        throw std::runtime_error("cannot create OBJ: " + path.string());
    }
    out.imbue(std::locale::classic());
    out << "# Raw Granny geometry; no basis conversion, placement, UV flip, or winding change.\n";
    out << "# OBJ vt records contain TextureCoordinates0 only; UV1 is retained in JSON.\n";
    out << "mtllib " << mtl_path.filename().string() << "\n";
    out << std::setprecision(9);

    std::uint64_t base_vertex = 1;
    for (const MeshInfo& mesh : meshes) {
        out << "\no " << mesh.obj_name << "\n";
        for (const PNT3322Vertex& vertex : mesh.vertices) {
            out << "v " << vertex.Position[0] << ' ' << vertex.Position[1] << ' '
                << vertex.Position[2] << '\n';
        }
        for (const PNT3322Vertex& vertex : mesh.vertices) {
            out << "vt " << vertex.UV0[0] << ' ' << vertex.UV0[1] << '\n';
        }
        for (const PNT3322Vertex& vertex : mesh.vertices) {
            out << "vn " << vertex.Normal[0] << ' ' << vertex.Normal[1] << ' '
                << vertex.Normal[2] << '\n';
        }

        int previous_material = std::numeric_limits<int>::min();
        int run_index = 0;
        const std::size_t triangle_count = mesh.indices.size() / 3;
        for (std::size_t triangle = 0; triangle < triangle_count; ++triangle) {
            const int material_index = mesh.triangle_materials[triangle];
            if (material_index != previous_material) {
                out << "g " << mesh.obj_name << "_part_" << std::setw(3)
                    << std::setfill('0') << run_index++ << std::setfill(' ') << '\n';
                if (material_index >= 0 &&
                    material_index < static_cast<int>(mesh.materials.size())) {
                    out << "usemtl " << mesh.materials[static_cast<std::size_t>(material_index)].obj_name
                        << '\n';
                } else {
                    out << "usemtl gr2_default\n";
                }
                previous_material = material_index;
            }

            out << "f";
            for (int corner = 0; corner < 3; ++corner) {
                const std::uint64_t obj_index = base_vertex +
                    mesh.indices[triangle * 3 + static_cast<std::size_t>(corner)];
                out << ' ' << obj_index << '/' << obj_index << '/' << obj_index;
            }
            out << '\n';
        }
        base_vertex += mesh.vertices.size();
    }
    if (!out) {
        throw std::runtime_error("write failed for OBJ: " + path.string());
    }
}

void WriteMtl(const fs::path& path, const std::vector<MeshInfo>& meshes) {
    std::ofstream out(path, std::ios::binary);
    if (!out) {
        throw std::runtime_error("cannot create MTL: " + path.string());
    }
    out.imbue(std::locale::classic());
    out << "# Texture paths are preserved from Granny; texture files are not copied.\n";
    out << "newmtl gr2_default\nKa 0 0 0\nKd 1 1 1\nd 1\nillum 1\n";
    for (const MeshInfo& mesh : meshes) {
        for (const MaterialInfo& material : mesh.materials) {
            out << "\nnewmtl " << material.obj_name
                << "\nKa 0 0 0\nKd 1 1 1\nd 1\nillum 1\n";
            if (!material.map_kd.empty()) {
                out << "map_Kd " << MtlTexturePath(material.map_kd) << '\n';
            }
            if (!material.opacity_texture.empty()) {
                out << "map_d " << MtlTexturePath(material.opacity_texture) << '\n';
            }
        }
    }
    if (!out) {
        throw std::runtime_error("write failed for MTL: " + path.string());
    }
}

void WriteVec3(std::ostream& out, const granny_real32* value) {
    out << '[' << value[0] << ", " << value[1] << ", " << value[2] << ']';
}

void WriteTransform(std::ostream& out, const granny_transform& transform) {
    out << "{\"flags\": " << transform.Flags << ", \"position\": ";
    WriteVec3(out, transform.Position);
    out << ", \"orientation\": [" << transform.Orientation[0] << ", "
        << transform.Orientation[1] << ", " << transform.Orientation[2] << ", "
        << transform.Orientation[3] << "], \"scale_shear\": [";
    for (int row = 0; row < 3; ++row) {
        if (row != 0) out << ", ";
        WriteVec3(out, transform.ScaleShear[row]);
    }
    out << "]}";
}

void WriteJson(const fs::path& path, const fs::path& input_path,
               granny_file_info const* info, const std::vector<MeshInfo>& meshes) {
    std::ofstream out(path, std::ios::binary);
    if (!out) {
        throw std::runtime_error("cannot create JSON: " + path.string());
    }
    out.imbue(std::locale::classic());
    out << std::setprecision(9);

    std::uint64_t total_vertices = 0;
    std::uint64_t total_indices = 0;
    for (const MeshInfo& mesh : meshes) {
        total_vertices += mesh.vertices.size();
        total_indices += mesh.indices.size();
    }

    out << "{\n"
        << "  \"input\": \"" << JsonEscape(input_path.string()) << "\",\n"
        << "  \"granny_sdk_version\": \"2.4.0.10\",\n"
        << "  \"coordinate_policy\": \"raw_granny\",\n"
        << "  \"uv_policy\": \"raw_no_v_flip\",\n"
        << "  \"obj_uv_channel\": \"TextureCoordinates0\",\n"
        << "  \"uv1_policy\": \"preserved_in_json_not_representable_in_obj\",\n"
        << "  \"winding_policy\": \"raw_index_order\",\n"
        << "  \"model_initial_placement_applied\": false,\n"
        << "  \"extracted_vertex_layout\": {\"name\": \"PNT3322\", \"stride_bytes\": "
        << sizeof(PNT3322Vertex)
        << ", \"components\": [{\"name\": \"Position\", \"count\": 3}, "
        << "{\"name\": \"Normal\", \"count\": 3}, "
        << "{\"name\": \"TextureCoordinates0\", \"count\": 2}, "
        << "{\"name\": \"TextureCoordinates1\", \"count\": 2}]},\n"
        << "  \"totals\": {\"meshes\": " << meshes.size()
        << ", \"vertices\": " << total_vertices
        << ", \"indices\": " << total_indices
        << ", \"triangles\": " << total_indices / 3 << "},\n";

    out << "  \"art_tool_info\": ";
    if (info->ArtToolInfo == nullptr) {
        out << "null,\n";
    } else {
        const granny_art_tool_info& art = *info->ArtToolInfo;
        out << "{\"name\": \"" << JsonEscape(SafeCString(art.FromArtToolName))
            << "\", \"major_revision\": " << art.ArtToolMajorRevision
            << ", \"minor_revision\": " << art.ArtToolMinorRevision
            << ", \"units_per_meter\": " << art.UnitsPerMeter << ", \"origin\": ";
        WriteVec3(out, art.Origin);
        out << ", \"right\": "; WriteVec3(out, art.RightVector);
        out << ", \"up\": "; WriteVec3(out, art.UpVector);
        out << ", \"back\": "; WriteVec3(out, art.BackVector);
        out << "},\n";
    }

    out << "  \"models\": [";
    for (int model_index = 0; model_index < info->ModelCount; ++model_index) {
        granny_model const* model = info->Models[model_index];
        if (model_index != 0) out << ',';
        out << "\n    ";
        if (model == nullptr) {
            out << "null";
            continue;
        }
        out << "{\"index\": " << model_index
            << ", \"name\": \"" << JsonEscape(SafeCString(model->Name))
            << "\", \"initial_placement\": ";
        WriteTransform(out, model->InitialPlacement);
        out << ", \"mesh_indices\": [";
        for (int binding = 0; binding < model->MeshBindingCount; ++binding) {
            if (binding != 0) out << ", ";
            out << FindMeshIndex(info, model->MeshBindings[binding].Mesh);
        }
        out << "]}";
    }
    if (info->ModelCount > 0) out << '\n';
    out << "  ],\n";

    out << "  \"meshes\": [";
    for (std::size_t mesh_index = 0; mesh_index < meshes.size(); ++mesh_index) {
        const MeshInfo& mesh = meshes[mesh_index];
        if (mesh_index != 0) out << ',';
        const std::size_t triangle_count = mesh.indices.size() / 3;
        const std::size_t unassigned = static_cast<std::size_t>(std::count(
            mesh.triangle_materials.begin(), mesh.triangle_materials.end(), -1));
        out << "\n    {\"index\": " << mesh_index
            << ", \"name\": \"" << JsonEscape(mesh.source_name)
            << "\", \"obj_name\": \"" << JsonEscape(mesh.obj_name)
            << "\", \"rigid\": " << (mesh.rigid ? "true" : "false")
            << ", \"double_sided_from_2x_name\": "
            << (mesh.double_sided_from_2x_name ? "true" : "false")
            << ", \"has_texture_coordinates0\": " << (mesh.has_uv0 ? "true" : "false")
            << ", \"has_texture_coordinates1\": " << (mesh.has_uv1 ? "true" : "false")
            << ", \"vertex_count\": " << mesh.vertices.size()
            << ", \"index_count\": " << mesh.indices.size()
            << ", \"triangle_count\": " << triangle_count
            << ", \"source_bytes_per_index\": " << mesh.source_bytes_per_index
            << ", \"unassigned_or_invalid_material_triangles\": " << unassigned
            << ", \"source_vertex_layout\": [";

        for (std::size_t member_index = 0;
             member_index < mesh.source_vertex_layout.size();
             ++member_index) {
            const VertexMemberInfo& member = mesh.source_vertex_layout[member_index];
            if (member_index != 0) out << ", ";
            out << "{\"name\": \"" << JsonEscape(member.name)
                << "\", \"type\": " << member.type
                << ", \"array_width\": " << member.array_width
                << ", \"component_count\": " << member.component_count << '}';
        }
        out << "], \"uv1\": ";
        if (!mesh.has_uv1) {
            out << "null";
        } else {
            out << '[';
            for (std::size_t vertex_index = 0; vertex_index < mesh.vertices.size(); ++vertex_index) {
                if (vertex_index != 0) out << ", ";
                const PNT3322Vertex& vertex = mesh.vertices[vertex_index];
                out << '[' << vertex.UV1[0] << ", " << vertex.UV1[1] << ']';
            }
            out << ']';
        }
        out << ", \"materials\": [";

        for (std::size_t material_index = 0; material_index < mesh.materials.size(); ++material_index) {
            const MaterialInfo& material = mesh.materials[material_index];
            if (material_index != 0) out << ", ";
            out << "{\"binding_index\": " << material.binding_index
                << ", \"name\": \"" << JsonEscape(material.source_name)
                << "\", \"obj_name\": \"" << JsonEscape(material.obj_name)
                << "\", \"texture_from_file\": \"" << JsonEscape(material.direct_texture)
                << "\", \"diffuse_texture_from_file\": \"" << JsonEscape(material.diffuse_texture)
                << "\", \"opacity_texture_from_file\": \"" << JsonEscape(material.opacity_texture)
                << "\", \"map_kd\": \"" << JsonEscape(material.map_kd)
                << "\", \"uses_eter_blend_maps\": "
                << (material.uses_eter_blend_maps ? "true" : "false") << '}';
        }
        out << "], \"triangle_groups\": [";
        for (std::size_t group_index = 0; group_index < mesh.triangle_groups.size(); ++group_index) {
            const TriangleGroupInfo& group = mesh.triangle_groups[group_index];
            if (group_index != 0) out << ", ";
            out << "{\"material_index\": " << group.material_index
                << ", \"first_triangle\": " << group.first_triangle
                << ", \"triangle_count\": " << group.triangle_count << '}';
        }
        out << "]}";
    }
    if (!meshes.empty()) out << '\n';
    out << "  ]\n}\n";
    if (!out) {
        throw std::runtime_error("write failed for JSON: " + path.string());
    }
}

} // namespace

int main(int argc, char** argv) {
    if (argc != 4 && argc != 5) {
        std::cerr << "Usage: gr2_extract.exe input.gr2 output.obj output.json [output.mtl]\n";
        return 1;
    }

    try {
        const fs::path input_path = argv[1];
        const fs::path obj_path = argv[2];
        const fs::path json_path = argv[3];
        fs::path mtl_path;
        if (argc == 5) {
            mtl_path = argv[4];
        } else {
            mtl_path = obj_path;
            mtl_path.replace_extension(".mtl");
        }

        if (!GrannyVersionsMatch) {
            throw std::runtime_error("granny2.dll does not match the 2.4.0.10 headers");
        }
        granny_log_callback callback = {};
        callback.Function = GrannyLog;
        callback.UserData = nullptr;
        GrannySetLogCallback(&callback);

        std::vector<unsigned char> input_bytes = ReadInput(input_path);
        GrannyFileHandle file(GrannyReadEntireFileFromMemory(
            static_cast<granny_int32x>(input_bytes.size()), input_bytes.data()));
        if (file.get() == nullptr) {
            throw std::runtime_error("GrannyReadEntireFileFromMemory rejected the input");
        }

        granny_file_info* info = GrannyGetFileInfo(file.get());
        if (info == nullptr) {
            throw std::runtime_error("GrannyGetFileInfo returned null");
        }
        if (info->MeshCount < 0 || (info->MeshCount > 0 && info->Meshes == nullptr)) {
            throw std::runtime_error("file has an invalid mesh array");
        }
        if (info->ModelCount < 0 || (info->ModelCount > 0 && info->Models == nullptr)) {
            throw std::runtime_error("file has an invalid model array");
        }
        ValidateMetadata(info);

        std::vector<MeshInfo> meshes;
        meshes.reserve(static_cast<std::size_t>(info->MeshCount));
        for (int mesh_index = 0; mesh_index < info->MeshCount; ++mesh_index) {
            meshes.push_back(ReadMesh(info->Meshes[mesh_index], mesh_index));
        }
        if (meshes.empty()) {
            throw std::runtime_error("file contains no meshes");
        }

        WriteObj(obj_path, mtl_path, meshes);
        WriteMtl(mtl_path, meshes);
        WriteJson(json_path, input_path, info, meshes);

        std::uint64_t total_vertices = 0;
        std::uint64_t total_indices = 0;
        for (const MeshInfo& mesh : meshes) {
            total_vertices += mesh.vertices.size();
            total_indices += mesh.indices.size();
        }
        std::cout << "Exported " << meshes.size() << " mesh(es), " << total_vertices
                  << " vertices, " << total_indices << " indices to "
                  << obj_path.string() << '\n';
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "gr2_extract: " << error.what() << '\n';
        return 2;
    }
}
