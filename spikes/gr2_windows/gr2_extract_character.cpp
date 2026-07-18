// Extractor de personajes GR2 (deformables): esqueleto, pesos y animaciones.
// Uso: gr2_extract_character.exe model.gr2 output.json [anim1.gr2 ...]
// Cada animación se muestrea a 30 Hz sobre la instancia del modelo, por lo
// que el resultado es la pose local por hueso y frame, sin curvas Granny.
#if defined(__GRANNY_VERSION__) && __GRANNY_VERSION__ != 4
#error "This extractor requires the recovered Granny 2.4 ABI (__GRANNY_VERSION__=4)"
#endif
#ifndef __GRANNY_VERSION__
#define __GRANNY_VERSION__ 4
#endif
#include "granny.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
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

constexpr double kSampleRateHz = 30.0;

struct SkinnedVertex {
    granny_real32 Position[3];
    granny_uint8 BoneWeights[4];
    granny_uint8 BoneIndices[4];
    granny_real32 Normal[3];
    granny_real32 UV[2];
};

static_assert(sizeof(SkinnedVertex) == sizeof(granny_real32) * 8 + 8,
              "SkinnedVertex must match granny_pwnt3432_vertex layout");

struct MaterialInfo {
    int binding_index = -1;
    std::string source_name;
    std::string direct_texture;
    std::string diffuse_texture;
    std::string opacity_texture;
};

struct TriangleGroupInfo {
    int material_index = -1;
    int first_triangle = 0;
    int triangle_count = 0;
};

struct MeshInfo {
    std::string source_name;
    bool rigid = false;
    std::vector<std::string> bone_bindings;
    std::vector<SkinnedVertex> vertices;
    std::vector<std::uint32_t> indices;
    std::vector<MaterialInfo> materials;
    std::vector<TriangleGroupInfo> triangle_groups;
};

struct BoneInfo {
    std::string name;
    int parent_index = -1;
    granny_transform local_transform{};
    granny_matrix_4x4 inverse_world{};
};

struct AnimationSample {
    std::string name;
    std::string source;
    double duration = 0.0;
    double time_step = 0.0;
    int frame_count = 0;
    // frames[frame][bone] -> transform
    std::vector<std::vector<granny_transform>> frames;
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
              << " origin=" << static_cast<int>(origin) << "] "
              << (message != nullptr ? message : "(no message)") << '\n';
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
                    out << "\\u00" << std::setw(2) << static_cast<unsigned int>(ch);
                } else {
                    out << static_cast<char>(ch);
                }
                break;
        }
    }
    return out.str();
}

void RequireFinite(granny_real32 value, const char* context) {
    if (!std::isfinite(value)) {
        throw std::runtime_error(std::string(context) + " contains a non-finite component");
    }
}

void ValidateTransform(const granny_transform& transform, const char* context) {
    for (int axis = 0; axis < 3; ++axis) {
        RequireFinite(transform.Position[axis], context);
    }
    for (granny_real32 value : transform.Orientation) {
        RequireFinite(value, context);
    }
    for (const granny_triple& row : transform.ScaleShear) {
        RequireFinite(row[0], context);
        RequireFinite(row[1], context);
        RequireFinite(row[2], context);
    }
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

MaterialInfo ReadMaterial(granny_material* material, int binding_index) {
    MaterialInfo result;
    result.binding_index = binding_index;
    if (material != nullptr) {
        result.source_name = SafeCString(material->Name);
        result.direct_texture = TexturePath(material->Texture);
        result.diffuse_texture = TexturePath(
            GrannyGetMaterialTextureByType(material, GrannyDiffuseColorTexture));
        result.opacity_texture = TexturePath(
            GrannyGetMaterialTextureByType(material, GrannyOpacityTexture));
    }
    return result;
}

MeshInfo ReadMesh(granny_mesh* mesh, int mesh_index) {
    if (mesh == nullptr) {
        throw std::runtime_error("file contains a null mesh pointer");
    }
    MeshInfo result;
    result.source_name = SafeCString(mesh->Name);
    result.rigid = GrannyMeshIsRigid(mesh);

    if (mesh->BoneBindingCount < 0 ||
        (mesh->BoneBindingCount > 0 && mesh->BoneBindings == nullptr)) {
        throw std::runtime_error("mesh has an invalid bone-binding array");
    }
    result.bone_bindings.reserve(static_cast<std::size_t>(mesh->BoneBindingCount));
    for (int binding = 0; binding < mesh->BoneBindingCount; ++binding) {
        result.bone_bindings.push_back(SafeCString(mesh->BoneBindings[binding].BoneName));
    }

    const granny_int32x vertex_count = GrannyGetMeshVertexCount(mesh);
    const granny_int32x index_count = GrannyGetMeshIndexCount(mesh);
    if (vertex_count < 0 || index_count < 0 || (index_count % 3) != 0) {
        throw std::runtime_error("mesh has invalid vertex or index counts");
    }
    result.vertices.assign(static_cast<std::size_t>(vertex_count), SkinnedVertex{});
    result.indices.resize(static_cast<std::size_t>(index_count));
    if (vertex_count > 0) {
        GrannyCopyMeshVertices(mesh, GrannyPWNT3432VertexType, result.vertices.data());
    }
    if (index_count > 0) {
        GrannyCopyMeshIndices(mesh, 4, result.indices.data());
    }
    if (result.rigid) {
        // Las mallas rígidas no traen pesos; cuelgan por entero de su primer
        // bone binding, igual que las trata el runtime original.
        if (result.bone_bindings.empty()) {
            std::ostringstream error;
            error << "mesh " << mesh_index << " is rigid but has no bone bindings";
            throw std::runtime_error(error.str());
        }
        for (SkinnedVertex& vertex : result.vertices) {
            vertex.BoneWeights[0] = 255;
            vertex.BoneWeights[1] = vertex.BoneWeights[2] = vertex.BoneWeights[3] = 0;
            vertex.BoneIndices[0] = 0;
            vertex.BoneIndices[1] = vertex.BoneIndices[2] = vertex.BoneIndices[3] = 0;
        }
    }

    for (int vertex_index = 0; vertex_index < vertex_count; ++vertex_index) {
        const SkinnedVertex& vertex = result.vertices[static_cast<std::size_t>(vertex_index)];
        const float values[] = {
            vertex.Position[0], vertex.Position[1], vertex.Position[2],
            vertex.Normal[0], vertex.Normal[1], vertex.Normal[2],
            vertex.UV[0], vertex.UV[1]
        };
        for (float value : values) {
            if (!std::isfinite(value)) {
                std::ostringstream error;
                error << "mesh " << mesh_index << " vertex " << vertex_index
                      << " contains a non-finite component";
                throw std::runtime_error(error.str());
            }
        }
        const int weight_sum = vertex.BoneWeights[0] + vertex.BoneWeights[1] +
                               vertex.BoneWeights[2] + vertex.BoneWeights[3];
        if (weight_sum == 0) {
            std::ostringstream error;
            error << "mesh " << mesh_index << " vertex " << vertex_index
                  << " has an all-zero bone weight set";
            throw std::runtime_error(error.str());
        }
        for (int slot = 0; slot < 4; ++slot) {
            if (vertex.BoneWeights[slot] > 0 &&
                static_cast<std::size_t>(vertex.BoneIndices[slot])
                    >= result.bone_bindings.size()) {
                std::ostringstream error;
                error << "mesh " << mesh_index << " vertex " << vertex_index
                      << " references bone binding " << int(vertex.BoneIndices[slot])
                      << " outside the binding table";
                throw std::runtime_error(error.str());
            }
        }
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
    for (int material_index = 0; material_index < mesh->MaterialBindingCount; ++material_index) {
        result.materials.push_back(ReadMaterial(
            mesh->MaterialBindings[material_index].Material, material_index));
    }

    const granny_int32x group_count = GrannyGetMeshTriangleGroupCount(mesh);
    granny_tri_material_group* groups = GrannyGetMeshTriangleGroups(mesh);
    if (group_count < 0 || (group_count > 0 && groups == nullptr)) {
        throw std::runtime_error("mesh reports invalid triangle groups");
    }
    const int triangle_count = index_count / 3;
    for (int group_index = 0; group_index < group_count; ++group_index) {
        const granny_tri_material_group& source = groups[group_index];
        if (source.TriFirst < 0 || source.TriCount < 0 ||
            source.TriFirst > triangle_count ||
            source.TriCount > triangle_count - source.TriFirst) {
            throw std::runtime_error("mesh contains an out-of-range triangle group");
        }
        TriangleGroupInfo group;
        group.material_index = source.MaterialIndex;
        group.first_triangle = source.TriFirst;
        group.triangle_count = source.TriCount;
        result.triangle_groups.push_back(group);
    }
    return result;
}

std::vector<BoneInfo> ReadSkeleton(granny_skeleton const* skeleton) {
    if (skeleton == nullptr) {
        throw std::runtime_error("model has no skeleton");
    }
    if (skeleton->BoneCount <= 0 || skeleton->Bones == nullptr) {
        throw std::runtime_error("skeleton has no bones");
    }
    std::vector<BoneInfo> bones;
    bones.reserve(static_cast<std::size_t>(skeleton->BoneCount));
    for (int bone_index = 0; bone_index < skeleton->BoneCount; ++bone_index) {
        const granny_bone& bone = skeleton->Bones[bone_index];
        BoneInfo info;
        info.name = SafeCString(bone.Name);
        info.parent_index = bone.ParentIndex;
        if (info.parent_index >= bone_index) {
            throw std::runtime_error("skeleton bones are not topologically ordered");
        }
        info.local_transform = bone.LocalTransform;
        ValidateTransform(info.local_transform, "bone local transform");
        std::memcpy(info.inverse_world, bone.InverseWorld4x4, sizeof(granny_matrix_4x4));
        for (int row = 0; row < 4; ++row) {
            for (int column = 0; column < 4; ++column) {
                RequireFinite(info.inverse_world[row][column], "bone inverse world matrix");
            }
        }
        bones.push_back(info);
    }
    return bones;
}

AnimationSample SampleAnimation(
    granny_model* model,
    int bone_count,
    const fs::path& animation_path) {
    std::vector<unsigned char> bytes = ReadInput(animation_path);
    GrannyFileHandle file(GrannyReadEntireFileFromMemory(
        static_cast<granny_int32x>(bytes.size()), bytes.data()));
    if (file.get() == nullptr) {
        throw std::runtime_error(
            "GrannyReadEntireFileFromMemory rejected animation: " + animation_path.string());
    }
    granny_file_info* info = GrannyGetFileInfo(file.get());
    if (info == nullptr || info->AnimationCount < 1 || info->Animations == nullptr ||
        info->Animations[0] == nullptr) {
        throw std::runtime_error(
            "animation file has no animations: " + animation_path.string());
    }
    granny_animation* animation = info->Animations[0];
    if (info->AnimationCount != 1) {
        std::cerr << "warning: " << animation_path.string() << " has "
                  << info->AnimationCount << " animations; sampling the first\n";
    }
    RequireFinite(animation->Duration, "animation duration");
    if (animation->Duration <= 0.0f) {
        throw std::runtime_error(
            "animation has a non-positive duration: " + animation_path.string());
    }

    AnimationSample result;
    result.name = animation_path.stem().string();
    result.source = animation_path.string();
    result.duration = animation->Duration;
    result.time_step = animation->TimeStep;
    const int last_frame = static_cast<int>(
        std::ceil(static_cast<double>(animation->Duration) * kSampleRateHz - 1e-6));
    result.frame_count = last_frame + 1;

    granny_model_instance* instance = GrannyInstantiateModel(model);
    if (instance == nullptr) {
        throw std::runtime_error("GrannyInstantiateModel failed");
    }
    granny_local_pose* pose = GrannyNewLocalPose(bone_count);
    if (pose == nullptr) {
        GrannyFreeModelInstance(instance);
        throw std::runtime_error("GrannyNewLocalPose failed");
    }

    granny_control* control = GrannyPlayControlledAnimation(0.0f, animation, instance);
    if (control == nullptr) {
        GrannyFreeLocalPose(pose);
        GrannyFreeModelInstance(instance);
        throw std::runtime_error(
            "GrannyPlayControlledAnimation failed for " + animation_path.string());
    }
    GrannySetControlLoopCount(control, 0);

    result.frames.reserve(static_cast<std::size_t>(result.frame_count));
    for (int frame = 0; frame < result.frame_count; ++frame) {
        double time = static_cast<double>(frame) / kSampleRateHz;
        if (time > static_cast<double>(animation->Duration)) {
            time = static_cast<double>(animation->Duration);
        }
        GrannySetModelClock(instance, static_cast<granny_real32>(time));
        GrannySampleModelAnimations(instance, 0, bone_count, pose);
        std::vector<granny_transform> bone_transforms;
        bone_transforms.reserve(static_cast<std::size_t>(bone_count));
        for (int bone = 0; bone < bone_count; ++bone) {
            granny_transform* transform = GrannyGetLocalPoseTransform(pose, bone);
            if (transform == nullptr) {
                GrannyFreeControl(control);
                GrannyFreeLocalPose(pose);
                GrannyFreeModelInstance(instance);
                throw std::runtime_error("GrannyGetLocalPoseTransform returned null");
            }
            ValidateTransform(*transform, "sampled bone transform");
            bone_transforms.push_back(*transform);
        }
        result.frames.push_back(std::move(bone_transforms));
    }

    GrannyFreeControl(control);
    GrannyFreeLocalPose(pose);
    GrannyFreeModelInstance(instance);
    return result;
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

void WriteJson(
    const fs::path& path,
    const fs::path& model_path,
    granny_file_info const* info,
    const std::vector<BoneInfo>& bones,
    const std::vector<MeshInfo>& meshes,
    const std::vector<AnimationSample>& animations) {
    std::ofstream out(path, std::ios::binary);
    if (!out) {
        throw std::runtime_error("cannot create JSON: " + path.string());
    }
    out.imbue(std::locale::classic());
    out << std::setprecision(9);

    out << "{\n"
        << "  \"input\": \"" << JsonEscape(model_path.string()) << "\",\n"
        << "  \"granny_sdk_version\": \"2.4.0.10\",\n"
        << "  \"kind\": \"character\",\n"
        << "  \"coordinate_policy\": \"raw_granny\",\n"
        << "  \"uv_policy\": \"raw_no_v_flip\",\n"
        << "  \"winding_policy\": \"raw_index_order\",\n"
        << "  \"model_initial_placement_applied\": false,\n"
        << "  \"weight_policy\": \"uint8_255_denominator\",\n"
        << "  \"animation_sample_rate_hz\": " << kSampleRateHz << ",\n";

    out << "  \"art_tool_info\": ";
    if (info->ArtToolInfo == nullptr) {
        out << "null,\n";
    } else {
        const granny_art_tool_info& art = *info->ArtToolInfo;
        out << "{\"name\": \"" << JsonEscape(SafeCString(art.FromArtToolName))
            << "\", \"units_per_meter\": " << art.UnitsPerMeter << ", \"origin\": ";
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
        out << '}';
    }
    if (info->ModelCount > 0) out << '\n';
    out << "  ],\n";

    out << "  \"skeleton\": {\"bone_count\": " << bones.size() << ", \"bones\": [";
    for (std::size_t bone_index = 0; bone_index < bones.size(); ++bone_index) {
        const BoneInfo& bone = bones[bone_index];
        if (bone_index != 0) out << ',';
        out << "\n    {\"index\": " << bone_index
            << ", \"name\": \"" << JsonEscape(bone.name)
            << "\", \"parent_index\": " << bone.parent_index
            << ", \"local_transform\": ";
        WriteTransform(out, bone.local_transform);
        out << ", \"inverse_world_4x4_rows\": [";
        for (int row = 0; row < 4; ++row) {
            if (row != 0) out << ", ";
            out << '[' << bone.inverse_world[row][0] << ", "
                << bone.inverse_world[row][1] << ", "
                << bone.inverse_world[row][2] << ", "
                << bone.inverse_world[row][3] << ']';
        }
        out << "]}";
    }
    if (!bones.empty()) out << '\n';
    out << "  ]},\n";

    out << "  \"meshes\": [";
    for (std::size_t mesh_index = 0; mesh_index < meshes.size(); ++mesh_index) {
        const MeshInfo& mesh = meshes[mesh_index];
        if (mesh_index != 0) out << ',';
        out << "\n    {\"index\": " << mesh_index
            << ", \"name\": \"" << JsonEscape(mesh.source_name)
            << "\", \"rigid\": " << (mesh.rigid ? "true" : "false")
            << ", \"vertex_count\": " << mesh.vertices.size()
            << ", \"index_count\": " << mesh.indices.size()
            << ", \"bone_bindings\": [";
        for (std::size_t binding = 0; binding < mesh.bone_bindings.size(); ++binding) {
            if (binding != 0) out << ", ";
            out << '"' << JsonEscape(mesh.bone_bindings[binding]) << '"';
        }
        out << "], \"materials\": [";
        for (std::size_t material_index = 0; material_index < mesh.materials.size();
             ++material_index) {
            const MaterialInfo& material = mesh.materials[material_index];
            if (material_index != 0) out << ", ";
            out << "{\"binding_index\": " << material.binding_index
                << ", \"name\": \"" << JsonEscape(material.source_name)
                << "\", \"texture_from_file\": \"" << JsonEscape(material.direct_texture)
                << "\", \"diffuse_texture_from_file\": \""
                << JsonEscape(material.diffuse_texture)
                << "\", \"opacity_texture_from_file\": \""
                << JsonEscape(material.opacity_texture) << "\"}";
        }
        out << "], \"triangle_groups\": [";
        for (std::size_t group_index = 0; group_index < mesh.triangle_groups.size();
             ++group_index) {
            const TriangleGroupInfo& group = mesh.triangle_groups[group_index];
            if (group_index != 0) out << ", ";
            out << "{\"material_index\": " << group.material_index
                << ", \"first_triangle\": " << group.first_triangle
                << ", \"triangle_count\": " << group.triangle_count << '}';
        }
        out << "], \"positions\": [";
        for (std::size_t vertex = 0; vertex < mesh.vertices.size(); ++vertex) {
            if (vertex != 0) out << ", ";
            WriteVec3(out, mesh.vertices[vertex].Position);
        }
        out << "], \"normals\": [";
        for (std::size_t vertex = 0; vertex < mesh.vertices.size(); ++vertex) {
            if (vertex != 0) out << ", ";
            WriteVec3(out, mesh.vertices[vertex].Normal);
        }
        out << "], \"uvs\": [";
        for (std::size_t vertex = 0; vertex < mesh.vertices.size(); ++vertex) {
            if (vertex != 0) out << ", ";
            out << '[' << mesh.vertices[vertex].UV[0] << ", "
                << mesh.vertices[vertex].UV[1] << ']';
        }
        out << "], \"bone_weights\": [";
        for (std::size_t vertex = 0; vertex < mesh.vertices.size(); ++vertex) {
            if (vertex != 0) out << ", ";
            const SkinnedVertex& skinned = mesh.vertices[vertex];
            out << '[' << int(skinned.BoneWeights[0]) << ", " << int(skinned.BoneWeights[1])
                << ", " << int(skinned.BoneWeights[2]) << ", "
                << int(skinned.BoneWeights[3]) << ']';
        }
        out << "], \"bone_indices\": [";
        for (std::size_t vertex = 0; vertex < mesh.vertices.size(); ++vertex) {
            if (vertex != 0) out << ", ";
            const SkinnedVertex& skinned = mesh.vertices[vertex];
            out << '[' << int(skinned.BoneIndices[0]) << ", " << int(skinned.BoneIndices[1])
                << ", " << int(skinned.BoneIndices[2]) << ", "
                << int(skinned.BoneIndices[3]) << ']';
        }
        out << "], \"indices\": [";
        for (std::size_t index = 0; index < mesh.indices.size(); ++index) {
            if (index != 0) out << ", ";
            out << mesh.indices[index];
        }
        out << "]}";
    }
    if (!meshes.empty()) out << '\n';
    out << "  ],\n";

    out << "  \"animations\": [";
    for (std::size_t animation_index = 0; animation_index < animations.size();
         ++animation_index) {
        const AnimationSample& animation = animations[animation_index];
        if (animation_index != 0) out << ',';
        out << "\n    {\"name\": \"" << JsonEscape(animation.name)
            << "\", \"source\": \"" << JsonEscape(animation.source)
            << "\", \"duration\": " << animation.duration
            << ", \"time_step\": " << animation.time_step
            << ", \"frame_count\": " << animation.frame_count
            << ", \"frames\": [";
        for (std::size_t frame = 0; frame < animation.frames.size(); ++frame) {
            if (frame != 0) out << ", ";
            out << '[';
            const std::vector<granny_transform>& transforms = animation.frames[frame];
            for (std::size_t bone = 0; bone < transforms.size(); ++bone) {
                if (bone != 0) out << ", ";
                WriteTransform(out, transforms[bone]);
            }
            out << ']';
        }
        out << "]}";
    }
    if (!animations.empty()) out << '\n';
    out << "  ]\n}\n";
    if (!out) {
        throw std::runtime_error("write failed for JSON: " + path.string());
    }
}

} // namespace

int main(int argc, char** argv) {
    if (argc < 3) {
        std::cerr << "Usage: gr2_extract_character.exe model.gr2 output.json [anim1.gr2 ...]\n";
        return 1;
    }

    try {
        const fs::path model_path = argv[1];
        const fs::path json_path = argv[2];

        if (!GrannyVersionsMatch) {
            throw std::runtime_error("granny2.dll does not match the 2.4.0.10 headers");
        }
        granny_log_callback callback = {};
        callback.Function = GrannyLog;
        callback.UserData = nullptr;
        GrannySetLogCallback(&callback);

        std::vector<unsigned char> model_bytes = ReadInput(model_path);
        GrannyFileHandle model_file(GrannyReadEntireFileFromMemory(
            static_cast<granny_int32x>(model_bytes.size()), model_bytes.data()));
        if (model_file.get() == nullptr) {
            throw std::runtime_error("GrannyReadEntireFileFromMemory rejected the model");
        }
        granny_file_info* info = GrannyGetFileInfo(model_file.get());
        if (info == nullptr) {
            throw std::runtime_error("GrannyGetFileInfo returned null");
        }
        if (info->ModelCount < 1 || info->Models == nullptr || info->Models[0] == nullptr) {
            throw std::runtime_error("character file must contain at least one model");
        }
        if (info->MeshCount < 1 || info->Meshes == nullptr) {
            throw std::runtime_error("character file contains no meshes");
        }
        granny_model* model = info->Models[0];
        std::vector<BoneInfo> bones = ReadSkeleton(model->Skeleton);

        std::vector<MeshInfo> meshes;
        meshes.reserve(static_cast<std::size_t>(info->MeshCount));
        bool any_deformable = false;
        for (int mesh_index = 0; mesh_index < info->MeshCount; ++mesh_index) {
            meshes.push_back(ReadMesh(info->Meshes[mesh_index], mesh_index));
            if (!meshes.back().rigid) {
                any_deformable = true;
            }
        }
        if (!any_deformable) {
            // Algunos personajes (piedras Metin, ciertos NPC) animan mallas
            // rígidas colgadas de huesos; sigue siendo válido. La nota va a
            // stdout para no disparar el manejo de errores de PowerShell.
            std::cout << "note: character has only rigid meshes bound to bones\n";
        }

        std::vector<AnimationSample> animations;
        for (int argument = 3; argument < argc; ++argument) {
            animations.push_back(SampleAnimation(
                model, static_cast<int>(bones.size()), fs::path(argv[argument])));
        }

        WriteJson(json_path, model_path, info, bones, meshes, animations);

        std::uint64_t total_vertices = 0;
        for (const MeshInfo& mesh : meshes) {
            total_vertices += mesh.vertices.size();
        }
        std::cout << "Exported " << meshes.size() << " mesh(es), " << bones.size()
                  << " bone(s), " << total_vertices << " vertices, "
                  << animations.size() << " animation(s) to " << json_path.string() << '\n';
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "gr2_extract_character: " << error.what() << '\n';
        return 2;
    }
}
